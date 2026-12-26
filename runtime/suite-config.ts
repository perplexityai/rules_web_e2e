import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

// Built into each suite by Bazel; only execution settings come from the launcher.
import { type PlaywrightTestConfig, type ReporterDescription } from '@playwright/test';

import {
  e2eConfig,
  componentBrowserConfig,
  visualConfig,
  processConfig,
  declaredBrowser,
} from './config.js';
import { screenshotMatching, type VisualMatching } from './matching.js';
import { remoteAppUrl } from './network.js';
import { defineConfig } from './playwright-test.js';
import { runContext } from './run-context.js';

const run = runContext();
const { mode, discoveryRoot: root, exportSnapshots } = run;
const processOwned = mode === 'process';
const visual = mode === 'visual' || mode === 'visual-spec';
const isolated = !!run.chromium;
const snapshotRoot = exportSnapshots ? path.join(run.outputs, 'snapshots') : run.snapshots;
const managedSnapshots = !visual && !!snapshotRoot;

/**
 * Playwright needs one test-harness instance. The caller owns its dependency
 * graph; validate that graph rather than replacing packages inside it.
 */
function checkPackages() {
  const resolve = (from: string, specifier: string) =>
    fs.realpathSync(createRequire(pathToFileURL(fs.realpathSync(from))).resolve(specifier));
  const declared = fs.realpathSync(run.playwrightPackage);
  const core = fs.realpathSync(path.join(run.playwrightCore, 'package.json'));
  const playwright = resolve(declared, 'playwright/package.json');
  if (resolve(playwright, 'playwright-core/package.json') !== core)
    throw new Error(
      'playwright_runtime.core must be the playwright-core package used by its test package',
    );
  for (const module of run.modules)
    if (resolve(module, '@playwright/test/package.json') !== declared)
      throw new Error(
        `Playwright package mismatch for ${path.relative(run.inputs, module)}: tests and config must resolve ` +
          'the same @playwright/test package declared by playwright_runtime; pass playwright = a caller-owned runtime target',
      );
}
// Workers load this config too, but the main process has already checked it.
if (process.env.TEST_WORKER_INDEX === undefined) checkPackages();

function snapshotPath(project = 'default') {
  return path.join(
    snapshotRoot!,
    project,
    '{testFilePath}-snapshots',
    '{arg}{-snapshotSuffix}{ext}',
  );
}
function snapshotExpect(expect: PlaywrightTestConfig['expect'], project?: string) {
  return {
    ...expect,
    toHaveScreenshot: { ...expect?.toHaveScreenshot, pathTemplate: snapshotPath(project) },
    toMatchAriaSnapshot: { ...expect?.toMatchAriaSnapshot, pathTemplate: snapshotPath(project) },
  };
}
const custom = run.config
  ? ((await import(pathToFileURL(run.config).href)).default as PlaywrightTestConfig)
  : {};
const runnerApp = !!run.appUrl;
if (!processOwned) {
  const configured = run.appUrl ?? custom.use?.baseURL;
  if (!configured) throw new Error('A config-only target must set use.baseURL');
  const url = remoteAppUrl(configured);
  for (const project of runnerApp ? [] : (custom.projects ?? []))
    if (project.use?.baseURL && new URL(project.use.baseURL).origin !== new URL(url).origin)
      throw new Error('Projects with different origins need separate browser targets');
  process.env.VRT_APP_URL = url;
}
const defaults = processOwned
  ? processConfig({ root })
  : visual
    ? visualConfig({ root })
    : mode === 'component'
      ? componentBrowserConfig({ root, gallery: process.env.VRT_APP_URL! })
      : e2eConfig({ root });
// Bazel declares the suite. Native projects may vary execution settings, but
// cannot silently repartition those inputs with a second discovery policy.
for (const [scope, selection] of [
  ['config', custom],
  ...(custom.projects ?? []).map(
    (project, index) => [`project ${project.name ?? index}`, project] as const,
  ),
] as const) {
  for (const key of ['testMatch', 'testIgnore', 'testDir'] as const)
    if (selection[key] !== undefined)
      throw new Error(
        `${scope}.${key} is unsupported: select compiled specs with the Bazel tests attribute; ` +
          'use separate targets for independent suites and fixtures for setup',
      );
}
if (visual && custom.projects)
  throw new Error(
    'Use separate visual targets and baseline directories instead of Playwright projects',
  );
const matching = run.matching
  ? ((await import(pathToFileURL(run.matching).href)).default as VisualMatching)
  : {};
// Resolve reporters from the consumer config, not this generated config's directory.
const builtInReporters = new Set([
  'blob',
  'dot',
  'line',
  'list',
  'github',
  'json',
  'junit',
  'null',
  'html',
  'perfetto',
]);
const reporters =
  typeof custom.reporter === 'string' ? [[custom.reporter] as [string]] : (custom.reporter ?? []);
const resolveReporter = run.config ? createRequire(pathToFileURL(run.config)).resolve : undefined;
const additionalReporters: ReporterDescription[] = reporters.map(
  ([name, ...options]) =>
    [builtInReporters.has(name) ? name : resolveReporter!(name), ...options] as ReporterDescription,
);
if (
  !visual &&
  !processOwned &&
  (custom.use?.connectOptions || custom.projects?.some((project) => project.use?.connectOptions))
)
  throw new Error('E2E and component tests launch host browsers; connectOptions is unsupported');

// Declared runtimes own executable selection; native launch options may tune it.
function isolatedUse(use: PlaywrightTestConfig['use']) {
  if (!isolated) return use;
  if (
    use?.channel ||
    use?.launchOptions?.executablePath ||
    use?.headless === false ||
    use?.launchOptions?.headless === false
  )
    throw new Error(
      'Isolated browser tests require the declared headless Chromium; channel, executablePath, and headed mode are unsupported',
    );
  const browser = declaredBrowser();
  return {
    ...use,
    headless: true,
    launchOptions: {
      ...use?.launchOptions,
      ...browser,
      args: [...(use?.launchOptions?.args ?? []), ...browser.args],
    },
  };
}
// Keep browser connections, baseline updates, and required reports managed.
const merged = defineConfig(defaults, custom);
const configDirectory = run.config ? path.dirname(run.config) : root;
const lifecycleModules = (value: string | string[] | undefined) =>
  value === undefined
    ? undefined
    : (Array.isArray(value) ? value : [value]).map((file) =>
        createRequire(path.join(configDirectory, 'package.json')).resolve(file),
      );
const loopback = new Set(['localhost', '127.0.0.1', '[::1]']);
const defaultPort = (url: URL) => url.port || (url.protocol === 'https:' ? '443' : '80');
const configuredApps = [
  custom.use?.baseURL,
  ...(custom.projects ?? []).map((project) => project.use?.baseURL),
]
  .filter((baseURL): baseURL is string => !!baseURL)
  .map((baseURL) => new URL(baseURL));
// The runner's app replaces a webServer that only backs a configured baseURL;
// servers for other ports, such as fixture APIs, still start.
function servesConfiguredApp(server: { url?: string; port?: number }) {
  if (!runnerApp) return false;
  return configuredApps.some((app) => {
    const local = loopback.has(app.hostname);
    if (server.url) {
      const url = new URL(server.url);
      return (
        url.origin === app.origin ||
        (local && loopback.has(url.hostname) && defaultPort(url) === defaultPort(app))
      );
    }
    return local && server.port !== undefined && String(server.port) === defaultPort(app);
  });
}
const webServers = (
  custom.webServer ? (Array.isArray(custom.webServer) ? custom.webServer : [custom.webServer]) : []
).filter((server) => !servesConfiguredApp(server));
const webServer = webServers.length
  ? webServers.map((server) => ({
      ...server,
      cwd: server.cwd ? path.resolve(configDirectory, server.cwd) : configDirectory,
      reuseExistingServer: false,
    }))
  : undefined;
const testMatch =
  mode === 'visual'
    ? '**/.rules-visual.spec.js'
    : run.testFiles.map(
        (file) => new RegExp('^' + file.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '$'),
      );
const managedUse = processOwned
  ? merged.use
  : {
      ...merged.use,
      ...(runnerApp ? { baseURL: defaults.use!.baseURL } : {}),
      connectOptions: defaults.use!.connectOptions,
      ...(visual ? { launchOptions: defaults.use!.launchOptions } : {}),
      browserName: 'chromium' as const,
    };
export default defineConfig(
  { ...merged, webServer: undefined },
  {
    testDir: root,
    testMatch,
    testIgnore: [],
    outputDir: defaults.outputDir,
    reporter: [
      ...(defaults.reporter as ReporterDescription[]),
      ...additionalReporters.filter(([name, options]) => name !== 'list' || options !== undefined),
    ],
    updateSnapshots: exportSnapshots ? 'all' : defaults.updateSnapshots,
    ...(managedSnapshots ? { updateSourceMethod: 'patch' as const } : {}),
    snapshotPathTemplate: visual
      ? defaults.snapshotPathTemplate
      : managedSnapshots
        ? snapshotPath()
        : custom.snapshotPathTemplate,
    webServer,
    globalSetup: [
      ...(lifecycleModules(custom.globalSetup) ?? []),
      fileURLToPath(new URL('./run-setup.js', import.meta.url)),
    ],
    globalTeardown: lifecycleModules(custom.globalTeardown),
    use: isolated && !visual ? isolatedUse(managedUse) : managedUse,
    ...(merged.projects
      ? {
          projects: merged.projects.map((project) => ({
            ...project,
            testDir: root,
            testMatch,
            testIgnore: [],
            outputDir: defaults.outputDir,
            snapshotPathTemplate: managedSnapshots
              ? snapshotPath(`project-${encodeURIComponent(project.name || '')}`)
              : (project.snapshotPathTemplate ?? custom.snapshotPathTemplate),
            ...(managedSnapshots
              ? {
                  expect: snapshotExpect(
                    { ...merged.expect, ...project.expect },
                    `project-${encodeURIComponent(project.name || '')}`,
                  ),
                }
              : {}),
            use: processOwned
              ? { ...managedUse, ...project.use }
              : isolatedUse({
                  ...managedUse,
                  ...project.use,
                  ...(runnerApp ? { baseURL: managedUse!.baseURL } : {}),
                  connectOptions: defaults.use!.connectOptions,
                  browserName: 'chromium' as const,
                }),
          })),
        }
      : {}),
    ...(managedSnapshots ? { expect: snapshotExpect(merged.expect) } : {}),
    ...(visual
      ? {
          expect: {
            ...merged.expect,
            toHaveScreenshot: {
              animations: 'disabled',
              caret: 'hide',
              scale: custom.expect?.toHaveScreenshot?.scale ?? 'css',
              ...screenshotMatching(matching),
            },
          },
        }
      : {}),
  },
);
