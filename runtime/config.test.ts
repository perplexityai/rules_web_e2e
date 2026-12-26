import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, realpathSync } from 'node:fs';
import { join } from 'node:path';
import { test, type TestContext } from 'node:test';
import { pathToFileURL } from 'node:url';

import { componentBrowserConfig } from './config.js';
import { runFixture } from './fixtures/run-context.js';
import type { RunContext } from './run-context.js';

let loads = 0;

/** Load the generated config as Playwright would, with one consumer config. */
function suite(t: TestContext, defaults: Partial<RunContext>) {
  const fixture = runFixture(t);
  const load = async (custom?: object | string, overrides: Partial<RunContext> = {}) => {
    const id = ++loads;
    const source = typeof custom === 'string' ? custom : JSON.stringify(custom);
    fixture.use({
      ...defaults,
      config: custom ? fixture.write(`config-${id}.js`, `export default ${source}`) : null,
      ...overrides,
    });
    const { default: config } = await import(
      new URL(`./suite-config.js?load=${id}`, import.meta.url).href
    );
    return config;
  };
  return { ...fixture, load };
}

test('snapshot export overrides caller paths without enabling ordinary-run writes', async (t) => {
  const { temp, load } = suite(t, { appUrl: 'http://localhost:1234' });
  const custom = {
    updateSnapshots: 'all',
    snapshotPathTemplate: '/source/{arg}{ext}',
    expect: {
      toHaveScreenshot: { pathTemplate: '/source/screens/{arg}{ext}' },
      toMatchAriaSnapshot: { pathTemplate: '/source/aria/{arg}{ext}' },
    },
    projects: [
      {
        name: 'desktop',
        snapshotPathTemplate: '/other/{arg}{ext}',
        expect: { toHaveScreenshot: { pathTemplate: '/project/{arg}{ext}' } },
      },
      { name: 'mobile', snapshotPathTemplate: '/other/mobile/{arg}{ext}' },
    ],
  };
  const ordinary = await load(custom);
  assert.equal(ordinary.updateSnapshots, 'none');
  assert.equal(ordinary.snapshotPathTemplate, '/source/{arg}{ext}');
  assert.equal(ordinary.projects[0].snapshotPathTemplate, '/other/{arg}{ext}');

  const config = await load(custom, { exportSnapshots: true });
  const exported = join(
    temp,
    'snapshots/default/{testFilePath}-snapshots/{arg}{-snapshotSuffix}{ext}',
  );
  assert.equal(config.updateSnapshots, 'all');
  assert.equal(config.snapshotPathTemplate, exported);
  assert.equal(config.expect.toHaveScreenshot.pathTemplate, exported);
  assert.equal(config.expect.toMatchAriaSnapshot.pathTemplate, exported);
  const [desktop, mobile] = config.projects;
  assert.equal(desktop.snapshotPathTemplate, exported.replace('/default/', '/project-desktop/'));
  assert.equal(desktop.expect.toHaveScreenshot.pathTemplate, desktop.snapshotPathTemplate);
  assert.equal(desktop.expect.toMatchAriaSnapshot.pathTemplate, desktop.snapshotPathTemplate);
  assert.notEqual(desktop.snapshotPathTemplate, mobile.snapshotPathTemplate);
});

test('component gallery resolves base paths for host browser launch', (t) => {
  runFixture(t).use({ appUrl: 'https://preview.example/app/' });
  const config = componentBrowserConfig({
    root: '/specs',
    gallery: './gallery.html?theme=dark',
  });
  assert.equal(config.use?.baseURL, 'https://preview.example/app/gallery.html?theme=dark');
  for (const gallery of [
    '',
    '//other.example/gallery',
    'https://other.example',
    'https://' + 'user:secret' + '@preview.example/gallery',
    '/gallery#fragment',
  ])
    assert.throws(() => componentBrowserConfig({ root: '/specs', gallery }));
});

test('compiled suite config preserves runner paths and accepts a pixel-count budget', async (t) => {
  const { temp, write, load } = suite(t, {
    mode: 'visual',
    chromium: '/runtime/chromium',
    appUrl: 'http://127.0.0.1:1234/',
  });
  const baselines = join(temp, 'baselines');
  const matching = write('matching.js', 'export default {maxDiffPixels: 7}');
  write('reporter.js', 'export default class Reporter {}');
  const setup = realpathSync(write('setup.js', 'export default async function setup() {}'));
  const config = await load(
    {
      outputDir: '/wrong',
      updateSnapshots: 'all',
      globalSetup: './setup.js',
      globalTeardown: ['./setup.js'],
      webServer: [
        { command: 'node app.js', port: 8080, reuseExistingServer: true },
        { command: 'node api.js', port: 8081, cwd: './backend' },
      ],
      expect: { toHaveScreenshot: { scale: 'device', maxDiffPixels: 999 } },
      reporter: [
        ['./reporter.js', { project: 'example' }],
        ['json', { outputFile: 'extra.json' }],
      ],
      use: {
        connectOptions: { wsEndpoint: 'ws://wrong' },
        viewport: { width: 500, height: 300 },
      },
    },
    { baselines, matching },
  );
  assert.equal(config.testDir, temp);
  assert.equal(config.outputDir, join(temp, 'artifacts'));
  assert.equal(config.updateSnapshots, 'none');
  assert.equal(config.snapshotPathTemplate, join(baselines, '{arg}{ext}'));
  // Otherwise one shard runs every test of the gallery's single spec.
  assert.equal(config.fullyParallel, true);
  assert.deepEqual(config.webServer, [
    { command: 'node app.js', port: 8080, cwd: temp, reuseExistingServer: false },
    { command: 'node api.js', port: 8081, cwd: join(temp, 'backend'), reuseExistingServer: false },
  ]);
  assert.equal(config.globalSetup[0], setup);
  assert.deepEqual(config.globalTeardown, [setup]);
  const junit = ['junit', { outputFile: process.env.XML_OUTPUT_FILE || join(temp, 'junit.xml') }];
  assert.deepEqual(config.reporter, [
    ['list'],
    junit,
    [realpathSync(join(temp, 'reporter.js')), { project: 'example' }],
    ['json', { outputFile: 'extra.json' }],
  ]);
  assert.equal(config.use.connectOptions, undefined);
  assert.equal(config.use.launchOptions.executablePath, '/runtime/chromium');
  assert.deepEqual(config.use.viewport, { width: 500, height: 300 });
  assert.equal(config.expect.toHaveScreenshot.maxDiffPixels, 7);
  assert.equal(config.expect.toHaveScreenshot.scale, 'device');
  assert.equal(config.expect.toHaveScreenshot.maxDiffPixelRatio, undefined);

  write('node_modules/consumer-reporter/package.json', '{"type":"module","exports":"./index.js"}');
  const reporter = write(
    'node_modules/consumer-reporter/index.js',
    'export default class Reporter {}',
  );
  const packaged = await load({ reporter: 'consumer-reporter' }, { baselines, matching });
  assert.equal(packaged.expect.toHaveScreenshot.scale, 'css');
  assert.deepEqual(packaged.reporter, [['list'], junit, [realpathSync(reporter)]]);

  // Consumer launch and connection overrides must not replace a declared browser.
  const declared = await load(
    {
      use: {
        connectOptions: { wsEndpoint: 'ws://elsewhere' },
        launchOptions: { executablePath: '/host/chrome', args: ['--proxy-server=elsewhere'] },
        viewport: { width: 800, height: 600 },
      },
    },
    { baselines },
  );
  assert.equal(declared.use.connectOptions, undefined);
  assert.deepEqual(declared.use.launchOptions, {
    executablePath: '/runtime/chromium',
    chromiumSandbox: false,
    args: ['--font-render-hinting=none', '--no-zygote'],
  });
  assert.deepEqual(declared.use.viewport, { width: 800, height: 600 });
});

test('compiled component suite preserves remote gallery paths and literal spec filenames', async (t) => {
  const file = '/compiled/[fixture].browser.spec.js';
  const { load } = suite(t, {
    mode: 'component',
    appUrl: 'https://preview.example/app/gallery.html?fixture=1',
    discoveryRoot: '/compiled',
    testFiles: [file],
  });
  const config = await load();
  assert.equal(config.use.baseURL, 'https://preview.example/app/gallery.html?fixture=1');
  assert.equal(config.testMatch[0].test(file), true);
  assert.equal(config.testMatch[0].test('/compiled/f.browser.spec.js'), false);
});

test('host suites reject remote connection overrides at config and project scope', async (t) => {
  const { load } = suite(t, { appUrl: 'http://localhost:1234' });
  const use = { connectOptions: { wsEndpoint: 'ws://elsewhere' } };
  for (const custom of [{ use }, { projects: [{ name: 'remote', use }] }])
    await assert.rejects(load(custom), /launch host browsers/);
  assert.equal((await load()).use.browserName, 'chromium');
});

test('suite config rejects explicit native discovery instead of broadening selection', async (t) => {
  const fixture = suite(t, { appUrl: 'http://localhost:1234' });
  const { temp } = fixture;
  const testFiles = ['auth', 'app'].map((name) => join(temp, `${name}.spec.js`));
  const load = (custom: object) => fixture.load(custom, { testFiles });
  for (const custom of [
    { testMatch: '*.spec.ts' },
    { testIgnore: [] },
    { testDir: '.' },
    {
      projects: [
        { name: 'setup', testMatch: '*.spec.js' },
        { name: 'app', dependencies: ['setup'] },
      ],
    },
    { projects: [{ name: 'app', testIgnore: '*.spec.js' }] },
    { projects: [{ name: 'app', testDir: './app' }] },
  ])
    await assert.rejects(
      load(custom),
      /unsupported: select compiled specs with the Bazel tests attribute/,
    );
  const viewport = { width: 390, height: 844 };
  const config = await load({
    projects: [{ name: 'desktop' }, { name: 'mobile', use: { viewport } }],
  });
  for (const project of config.projects)
    assert.deepEqual(
      ['auth', 'app', 'undeclared'].filter((name) =>
        project.testMatch.some((pattern: RegExp) => pattern.test(join(temp, `${name}.spec.js`))),
      ),
      ['auth', 'app'],
    );
  assert.deepEqual(config.projects[1].use.viewport, viewport);
});

test('isolated ordinary suites preserve projects but reject host browser selection', async (t) => {
  const { load } = suite(t, {
    chromium: '/declared/chromium',
    appUrl: 'http://127.0.0.1:1234',
  });
  const config = await load({
    use: { launchOptions: { args: ['--disable-gpu'] } },
    projects: [{ name: 'rtl', use: { locale: 'ar' } }],
  });
  assert.equal(config.updateSnapshots, 'none');
  assert.equal(config.projects[0].use.locale, 'ar');
  assert.equal(config.projects[0].use.launchOptions.executablePath, '/declared/chromium');
  assert.deepEqual(config.projects[0].use.launchOptions.args, [
    '--disable-gpu',
    '--font-render-hinting=none',
    '--no-zygote',
  ]);
  for (const custom of [
    { use: { channel: 'chrome' } },
    { projects: [{ use: { launchOptions: { executablePath: '/host/chrome' } } }] },
    { use: { headless: false } },
  ])
    await assert.rejects(load(custom), /declared headless Chromium/);
});

for (const sandbox of [true, false])
  test(`the launcher, not the caller, turns the Chromium sandbox ${sandbox ? 'on' : 'off'}`, async (t) => {
    const { load } = suite(t, {
      chromium: '/declared/chromium',
      chromiumSandbox: sandbox,
      appUrl: 'http://127.0.0.1:1234',
    });
    const config = await load({
      use: { launchOptions: { chromiumSandbox: !sandbox, args: ['--disable-gpu'] } },
    });
    assert.deepEqual(config.use.launchOptions, {
      executablePath: '/declared/chromium',
      chromiumSandbox: sandbox,
      args: ['--disable-gpu', '--font-render-hinting=none', ...(sandbox ? [] : ['--no-zygote'])],
    });
  });

test('config-only suites resolve the application URL in Playwright and reject incompatible origins', async (t) => {
  const { temp, load } = suite(t, { chromium: '/declared/chromium' });
  for (const [custom, error] of [
    [{}, /must set use.baseURL/],
    [{ use: { baseURL: 'http://' + 'user:secret' + '@127.0.0.1:1234/' } }, /without credentials/],
    [
      {
        use: { baseURL: 'http://127.0.0.1:1234/' },
        projects: [{ use: { baseURL: 'http://127.0.0.1:5678/' } }],
      },
      /different origins/,
    ],
  ] as const)
    await assert.rejects(load(custom), error);
  const config = await load({
    use: { baseURL: 'http://127.0.0.1:1234/app/' },
    projects: [{ name: 'nested', use: { baseURL: 'http://127.0.0.1:1234/other/' } }],
  });
  assert.equal(config.use.baseURL, 'http://127.0.0.1:1234/app/');
  assert.equal(config.projects[0].use.baseURL, 'http://127.0.0.1:1234/other/');
  // Workers inherit the resolved URL and load the config again.
  const worker = spawnSync(
    process.execPath,
    [
      '--input-type=module',
      '-e',
      `const {default: config} = await import(${JSON.stringify(new URL('./suite-config.js', import.meta.url).href)});
console.log(JSON.stringify([config.use.baseURL, config.projects[0].use.baseURL]));`,
    ],
    { env: { ...process.env, TEST_WORKER_INDEX: '0' }, cwd: temp, encoding: 'utf8' },
  );
  assert.equal(worker.status, 0, worker.stderr);
  assert.deepEqual(JSON.parse(worker.stdout), [
    'http://127.0.0.1:1234/app/',
    'http://127.0.0.1:1234/other/',
  ]);
});

test('runner app URLs replace the config baseURL and the webServer that serves it', async (t) => {
  const { temp, load } = suite(t, {
    chromium: '/declared/chromium',
    appUrl: 'http://127.0.0.1:4321/',
  });
  const api = { command: 'node api.js', port: 8081 };
  const shared = {
    use: { baseURL: 'http://localhost:5173/app/' },
    projects: [{ name: 'nested', use: { baseURL: 'http://localhost:5173/other/' } }],
  };
  const remaining = [{ ...api, cwd: temp, reuseExistingServer: false }];
  for (const [custom, expected] of [
    [
      {
        ...shared,
        webServer: [{ command: 'vite preview', url: 'http://localhost:5173/app/' }, api],
      },
      remaining,
    ],
    [{ ...shared, webServer: [{ command: 'vite preview', port: 5173 }, api] }, remaining],
    [
      {
        webServer: { command: 'vite preview', url: 'http://localhost:5173/' },
        projects: [{ name: 'desktop', use: { baseURL: 'http://localhost:5173/' } }],
      },
      [],
    ],
  ] as const) {
    const config = await load(custom);
    assert.equal(config.use.baseURL, 'http://127.0.0.1:4321/');
    assert.equal(config.projects[0].use.baseURL, 'http://127.0.0.1:4321/');
    assert.deepEqual(config.webServer, expected);
  }
});

test('a spec that resolves another Playwright package is rejected', async (t) => {
  const { write, load } = suite(t, { appUrl: 'http://localhost:1234' });
  write('other/node_modules/@playwright/test/package.json', '{"name":"@playwright/test"}');
  const spec = write('other/app.spec.js', '');
  await assert.rejects(load(undefined, { modules: [spec] }), /package mismatch for other\/app/);
});

test('a harness that cannot resolve Playwright itself loads the declared package', async (t) => {
  const { temp, use } = runFixture(t);
  use();
  for (const name of ['playwright-test.js', 'run-context.js'])
    copyFileSync(new URL(`./${name}`, import.meta.url), join(temp, name));
  const harness = await import(pathToFileURL(join(temp, 'playwright-test.js')).href);
  const declared = await import('@playwright/test');
  assert.equal(harness.test, declared.test);
});
