import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';

import { chromium, type Browser, type FullConfig } from '@playwright/test';

import { runFixture } from './fixtures/run-context.js';
import setup from './run-setup.js';

test('setup checks each selected browser and closes a mismatched browser', async (t) => {
  const { temp, write, use } = runFixture(t);
  write(
    'browsers.json',
    JSON.stringify({
      browsers: [{ name: 'chromium-headless-shell', browserVersion: '153.0.8010.12' }],
    }),
  );
  use({ playwrightCore: temp });
  let closed = 0;
  const launch = t.mock.method(
    chromium,
    'launch',
    async () =>
      ({
        version: () => (closed === 0 ? '153.0.8010.12' : '152.0.0.1'),
        close: async () => {
          closed++;
        },
      }) as Browser,
  );
  const full = {
    headless: false,
    channel: 'chromium',
    launchOptions: { executablePath: '/caller/chrome' },
  };
  await assert.rejects(
    setup({
      projects: [{ use: { headless: true } }, { use: { headless: true } }, { use: full }],
    } as FullConfig),
    /expects 153\.0\.8010\.12, got 152\.0\.0\.1/,
  );
  assert.equal(closed, 2);
  assert.deepEqual(
    launch.mock.calls.map((call) => call.arguments[0]),
    [
      { headless: true },
      { headless: false, channel: 'chromium', executablePath: '/caller/chrome' },
    ],
  );
});

test('setup records the declared baselines an update will be checked against', async (t) => {
  const { temp, write, use } = runFixture(t);
  write('images/a.png', 'a');
  write('images/nested/b.txt', 'b');
  const output = path.join(temp, 'before.json');
  use({ mode: 'process', hash: { directory: path.join(temp, 'images'), output } });
  await setup({ projects: [] } as unknown as FullConfig);
  assert.deepEqual(Object.keys(JSON.parse(fs.readFileSync(output, 'utf8')).hashes), [
    'a.png',
    'nested/b.txt',
  ]);
});
