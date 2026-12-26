import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { testArguments } from './arguments.js';
import { baselineHashes, validateBaselines } from './baselines.js';
import { browserRuntime, type BrowserRuntime } from './browser-runtime.js';
import { manageChild } from './child-process.js';
import { hostBrowserEnvironment } from './host-browser.js';
import { browserTempRoot, removeScratch, testEnvironment } from './isolation.js';
import { remoteAppUrl } from './network.js';
import { forwardOutput } from './output.js';
import { pinnedChromium } from './pinned-chromium.js';
import { parseExecutionMode, parseHostExecution } from './remote-job.js';
import { validateChromiumVersion } from './versions.js';

function required(name: string) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}`);
  return value;
}

async function main() {
  const temp = fs.realpathSync(
    fs.mkdtempSync(
      path.join(browserTempRoot(fs.realpathSync(process.env.TEST_TMPDIR || os.tmpdir())), 'vrt-'),
    ),
  );
  let failure: { error: unknown } | undefined;
  try {
    await run(temp);
  } catch (error) {
    failure = { error };
  }
  try {
    removeScratch(temp);
  } catch (cleanupError) {
    if (!failure && !process.exitCode) throw cleanupError;
    // The run's failure or exit status is the actionable result; report
    // cleanup without replacing it.
    console.error('VRT scratch cleanup also failed:', cleanupError);
  }
  if (failure) throw failure.error;
}

async function run(temp: string) {
  const processOwned = required('VRT_MODE') === 'process';
  const gallery = required('VRT_MODE') === 'visual';
  const visual = gallery || required('VRT_MODE') === 'visual-spec';
  const remote = remoteAppUrl(process.env);
  const args = process.argv.slice(2);
  const update = args.includes('--update');
  const exportSnapshots = !visual && args.includes('--export-snapshots');
  const snapshotRelative = process.env.VRT_SNAPSHOT_RELATIVE || '';
  const snapshotCapture = process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT
    ? path.isAbsolute(process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT)
      ? process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT
      : path.resolve(required('JS_BINARY__EXECROOT'), process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT)
    : undefined;
  if (!visual && update) throw new Error('E2E tests do not update baselines');
  const captureOutput = update ? process.env.VRT_CAPTURE_OUTPUT : undefined;
  if (update && !captureOutput) throw new Error('Use the Bazel .update target to update baselines');
  const outputs =
    (snapshotCapture
      ? path.join(snapshotCapture, 'artifacts')
      : process.env.TEST_UNDECLARED_OUTPUTS_DIR) ||
    fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-artifacts-'));
  fs.mkdirSync(outputs, { recursive: true });
  const inputs = process.env.RUNFILES_DIR || required('JS_BINARY__RUNFILES');
  const input = (relative: string) => path.join(inputs, relative);
  const workspace = required('VRT_DESCRIPTOR').split('/')[0];
  const snapshotInputs = snapshotRelative
    ? path.join(inputs, workspace, snapshotRelative)
    : undefined;
  if (snapshotCapture) {
    if (!exportSnapshots || !snapshotInputs)
      throw new Error('Snapshot capture requires export mode and snapshot_dir');
    fs.writeFileSync(
      path.join(snapshotCapture, 'baseline-before.json'),
      JSON.stringify({ hashes: baselineHashes(snapshotInputs, true, true) }),
    );
  }
  const descriptorPath = input(required('VRT_DESCRIPTOR'));
  const descriptor = JSON.parse(fs.readFileSync(descriptorPath, 'utf8')) as {
    environment: Record<string, string>;
    fileEnvironment: Record<string, string>;
    harness: string;
    tests: string[];
    browser?: (BrowserRuntime & { loader: string }) | null;
    browserLabel?: string | null;
    playwright: {
      test: string;
      core: string;
      version: string;
    };
  };
  const fileEnvironment = Object.fromEntries(
    Object.entries(descriptor.fileEnvironment).map(([name, file]) => [name, input(file)]),
  );
  // Keep js_test specs inside runfiles. With rules_js fs patches, Node then
  // resolves imports from declared inputs instead of the host execroot.
  // Declared-browser runs use plain Node without those patches, where
  // Playwright discovery skips symlinked specs, so they keep real paths.
  const testFiles = descriptor.tests.map((name) =>
    descriptor.browser ? fs.realpathSync(input(name)) : input(name),
  );
  let discoveryRoot = testFiles.length ? path.dirname(testFiles[0]) : inputs;
  while (testFiles.some((file) => path.relative(discoveryRoot, file).split(path.sep)[0] === '..'))
    discoveryRoot = path.dirname(discoveryRoot);
  const selectors = testArguments(visual, args, descriptor.tests, process.env);
  if (exportSnapshots)
    fs.writeFileSync(
      path.join(outputs, 'snapshot-sources.json'),
      JSON.stringify(
        Object.fromEntries(
          testFiles.map((file, index) => [
            path.relative(discoveryRoot, file),
            descriptor.tests[index],
          ]),
        ),
      ),
    );
  if (visual && !descriptor.browser) throw new Error('VRT requires a declared browser runtime');
  const execution = descriptor.browser ? parseExecutionMode(process.env.VRT_EXECUTION) : undefined;
  const hostExecution = descriptor.browser
    ? parseHostExecution(process.env.VRT_HOST_EXECUTION)
    : true;
  const declaredBrowser = descriptor.browser
    ? browserRuntime(inputs, descriptor.browser)
    : undefined;
  // Local execution mounts the runtime as /lib, so the ELF interpreter already
  // is the runtime loader; launching through it there would also hide the
  // titles of zygote-forked renderers behind the loader's path.
  if (declaredBrowser && descriptor.browser && execution !== 'local')
    declaredBrowser.env.VRT_CHROMIUM_EXECUTABLE = pinnedChromium({
      label: descriptor.browserLabel ?? descriptor.browser.root,
      root: path.join(inputs, descriptor.browser.root),
      executable: declaredBrowser.env.VRT_CHROMIUM_EXECUTABLE,
      loader: descriptor.browser.loader,
      libraryDirs: descriptor.browser.libraryDirs,
      directory: path.join(temp, 'chromium'),
    });
  const hostEnv =
    declaredBrowser || processOwned
      ? {}
      : hostBrowserEnvironment(
          fileEnvironment.PLAYWRIGHT_BROWSERS_PATH,
          process.env.PLAYWRIGHT_BROWSERS_PATH,
        );
  // The rules_js wrapper loads the fs patches into Playwright and its workers.
  const node = declaredBrowser?.node || required('JS_BINARY__NODE_WRAPPER');
  const testRoot = processOwned ? path.join(inputs, workspace) : path.dirname(descriptorPath);
  const config = fs.realpathSync(path.join(input(descriptor.harness), 'suite-config.js'));
  const generated = path.dirname(config);
  const configOverride = descriptor.fileEnvironment.VRT_CONFIG_OVERRIDE;
  const modules = [...descriptor.tests, ...(configOverride ? [configOverride] : [])];
  const modulePackage = (module: string) =>
    path.dirname(
      createRequire(pathToFileURL(fs.realpathSync(input(module)))).resolve(
        '@playwright/test/package.json',
      ),
    );
  // Bazel may materialize runfile directories while symlinking their files.
  // Resolve a package file so directory aliases retain one module identity.
  const testPackage = path.dirname(
    fs.realpathSync(path.join(input(descriptor.playwright.test), 'package.json')),
  );
  const playwrightPackage = createRequire(path.join(testPackage, 'package.json')).resolve(
    'playwright/package.json',
  );
  const resolvedCore = path.dirname(
    createRequire(playwrightPackage).resolve('playwright-core/package.json'),
  );
  const core = path.dirname(
    fs.realpathSync(path.join(input(descriptor.playwright.core), 'package.json')),
  );
  if (fs.realpathSync(resolvedCore) !== fs.realpathSync(core))
    throw new Error(
      'playwright_runtime.core must be the playwright-core package used by its test package',
    );
  // Playwright requires one test-harness instance. The caller owns its dependency
  // graph; validate that graph rather than replacing packages inside it.
  for (const module of modules) {
    const directory = modulePackage(module);
    if (fs.realpathSync(directory) !== fs.realpathSync(testPackage))
      throw new Error(
        `Playwright package mismatch for ${module}: tests and config must resolve ` +
          'the same @playwright/test package declared by playwright_runtime; pass playwright = a caller-owned runtime target',
      );
  }
  const baselineInputs = visual
    ? path.join(inputs, workspace, required('VRT_BASELINE_RELATIVE'))
    : undefined;
  if (captureOutput)
    fs.writeFileSync(
      path.join(outputs, 'baseline-before.json'),
      JSON.stringify({
        hashes: baselineInputs ? baselineHashes(baselineInputs, true) : {},
      }),
    );
  // Comparisons read immutable runfiles; only capture needs writable snapshots.
  const baselines = captureOutput || baselineInputs!;
  if (update) fs.mkdirSync(baselines, { recursive: true });
  const fixtureEnv = testEnvironment(
    process.env,
    [...(JSON.parse(required('VRT_ENV_NAMES')) as string[]), 'TEST_RUN_NUMBER', 'TEST_RANDOM_SEED'],
    temp,
  );
  const env: NodeJS.ProcessEnv = {
    ...fixtureEnv,
    ...hostEnv,
    ...declaredBrowser?.env,
    ...descriptor.environment,
    ...fileEnvironment,
    NODE_OPTIONS: [
      fixtureEnv.NODE_OPTIONS || '',
      `--import=${JSON.stringify(fileURLToPath(new URL('./declared-inputs-hook.js', import.meta.url)))}`,
      declaredBrowser
        ? `--import=${JSON.stringify(fileURLToPath(new URL('./process-shell.js', import.meta.url)))}`
        : '',
    ]
      .filter(Boolean)
      .join(' '),
    // The node wrapper and fs patches read their configuration from JS_BINARY__*.
    ...Object.fromEntries(
      Object.entries(process.env).filter(([name]) => name.startsWith('JS_BINARY__')),
    ),
    VRT_INPUTS: inputs,
    VRT_PLAYWRIGHT_CORE: core,
    VRT_PLAYWRIGHT_PACKAGE: path.join(testPackage, 'package.json'),
    VRT_ISOLATED: declaredBrowser ? '1' : '0',
    VRT_HOST_EXECUTION: hostExecution ? '1' : '0',
    VRT_EXECUTION: execution ?? '',
    VRT_MODE: required('VRT_MODE'),
    VRT_TEST_ROOT: gallery ? generated : discoveryRoot,
    VRT_TEST_FILES: JSON.stringify(testFiles),
    VRT_UPDATE: update ? '1' : '0',
    VRT_EXPORT_SNAPSHOTS: exportSnapshots ? '1' : '0',
    VRT_SNAPSHOT_ROOT: snapshotRelative ? path.join(inputs, workspace, snapshotRelative) : '',
    VRT_BASELINES: baselines,
    VRT_OUTPUTS: outputs,
    VRT_VISUAL_CATALOG:
      fileEnvironment.VRT_VISUAL_CATALOG || path.join(temp, 'visual-catalog.json'),
    VRT_CACHE: path.join(temp, 'server-cache'),
    RUNFILES_DIR: inputs,
    RUNFILES: inputs,
    RUNFILES_MANIFEST_FILE: '',
    TEST_WORKSPACE: workspace,
    BAZEL_WORKSPACE: workspace,
    BAZEL_BINDIR: '.',
    TEST_TMPDIR: temp,
    TEST_UNDECLARED_OUTPUTS_DIR: outputs,
    XML_OUTPUT_FILE: process.env.XML_OUTPUT_FILE,
    PATH: `${path.dirname(node)}:/usr/bin:/bin`,
  };
  if (declaredBrowser) {
    const actual = execFileSync(declaredBrowser.env.VRT_CHROMIUM_EXECUTABLE, ['--version'], {
      env,
      encoding: 'utf8',
      timeout: 15_000,
    });
    validateChromiumVersion(
      JSON.parse(fs.readFileSync(path.join(core, 'browsers.json'), 'utf8')),
      actual,
    );
  }
  const children: ReturnType<typeof manageChild>[] = [];
  let succeeded = false;
  const killChildren = () => {
    for (const child of children) child.stop();
  };
  let interrupted = false;
  const onSignal = () => {
    interrupted = true;
    killChildren();
  };
  process.once('SIGTERM', onSignal);
  process.once('SIGINT', onSignal);
  try {
    let appUrl = remote;
    if (
      !appUrl &&
      !processOwned &&
      (fileEnvironment.VRT_CUSTOM_SERVER || fileEnvironment.VRT_SHELL)
    ) {
      const server = spawn(node, [fileURLToPath(new URL('./server.js', import.meta.url))], {
        cwd: testRoot,
        env,
        detached: true,
        stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
      });
      if (server.stdout) forwardOutput(server.stdout, process.stdout);
      if (server.stderr) forwardOutput(server.stderr, process.stderr);
      children.push(manageChild(server));
      appUrl = await new Promise<string>((resolve, reject) => {
        const timer = process.env.TEST_TIMEOUT
          ? undefined
          : setTimeout(() => reject(new Error('Fixture server startup timed out')), 30_000);
        server.once('error', (error) => {
          clearTimeout(timer);
          reject(error);
        });
        server.once('exit', (code) => {
          clearTimeout(timer);
          reject(new Error(`Fixture server exited: ${code}`));
        });
        server.once('message', (message: { url: string }) => {
          clearTimeout(timer);
          resolve(message.url);
        });
      });
    }
    if (interrupted) throw new Error('VRT interrupted');
    const run = (discover: boolean) =>
      new Promise<number>((resolve, reject) => {
        const child = spawn(
          node,
          [
            path.join(testPackage, 'cli.js'),
            'test',
            '--config',
            config,
            ...(discover ? [] : selectors),
          ],
          {
            cwd: testRoot,
            stdio: ['inherit', 'pipe', 'pipe'],
            detached: true,
            env: {
              ...env,
              VRT_DISCOVER: discover ? '1' : '0',
              VRT_APP_URL: appUrl,
              VRT_APP_URL_SOURCE: appUrl ? 'runner' : undefined,
            },
          },
        );
        if (child.stdout) forwardOutput(child.stdout, process.stdout);
        if (child.stderr) forwardOutput(child.stderr, process.stderr);
        const managed = manageChild(child, processOwned);
        children.push(managed);
        let timedOut = false;
        const timer = process.env.TEST_TIMEOUT
          ? undefined
          : setTimeout(
              () => {
                timedOut = true;
                console.error('VRT exceeded its execution timeout');
                killChildren();
              },
              Number(required('VRT_TIMEOUT_MS')),
            );
        managed.closed.then(
          (code) => {
            clearTimeout(timer);
            resolve(timedOut || interrupted ? 1 : (code ?? 1));
          },
          (error) => {
            clearTimeout(timer);
            reject(error);
          },
        );
      });
    const discoveryCode = gallery && !fileEnvironment.VRT_VISUAL_CATALOG ? await run(true) : 0;
    const code = discoveryCode === 0 ? await run(false) : discoveryCode;
    if (code !== 0) {
      // Captures already live in the declared outputs, including partial failures.
      process.exitCode = code;
      console.error(`VRT artifacts: ${outputs}`);
      return;
    }
    if (snapshotCapture) {
      const captured = path.join(outputs, 'snapshots');
      if (!Object.keys(baselineHashes(captured, false, true)).length)
        throw new Error('Capture produced no snapshots; nothing was applied');
    }
    if (captureOutput) {
      validateBaselines(baselines, true);
      console.log(`Captured baselines: ${captureOutput}`);
    }
    succeeded = true;
  } finally {
    killChildren();
    await Promise.allSettled(children.map((child) => child.closed));
    if (interrupted) process.exitCode = 143;
    if (
      succeeded &&
      !process.env.TEST_UNDECLARED_OUTPUTS_DIR &&
      !exportSnapshots &&
      !snapshotCapture
    )
      removeScratch(outputs);
    process.removeListener('SIGTERM', onSignal);
    process.removeListener('SIGINT', onSignal);
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
