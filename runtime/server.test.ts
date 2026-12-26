import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import type { Readable } from 'node:stream';
import { text } from 'node:stream/consumers';
import { test, type TestContext } from 'node:test';
import { fileURLToPath } from 'node:url';

import { runFixture } from './fixtures/run-context.js';
import type { RunContext } from './run-context.js';

const fixtureTimeoutMs = 3_000;

function serverFixture(t: TestContext) {
  const { temp: root, use } = runFixture(t);
  let stop: (() => Promise<void>) | undefined;
  t.after(() => stop?.());
  function start(context: Partial<RunContext>, env: NodeJS.ProcessEnv = {}) {
    use({ chromium: '/declared/chromium', ...context });
    const server = spawn(
      process.env.JS_BINARY__NODE_BINARY || process.execPath,
      [fileURLToPath(new URL('./server.js', import.meta.url))],
      {
        cwd: root,
        stdio: ['ignore', 'ignore', env.INVALID_SERVER_URL ? 'pipe' : 'inherit', 'pipe'],
        env: { VRT_RUN: process.env.VRT_RUN, ...env },
      },
    );
    const closed = once(server, 'close');
    stop = async () => {
      server.kill('SIGKILL');
      await closed;
    };
    const waitForUrl = async () => {
      const url = await text(server.stdio[3] as Readable);
      assert.ok(url, 'server exited before reporting its URL');
      return url;
    };
    return { child: server, closed, waitForUrl };
  }
  return { root, start };
}

for (const [immutable, expected] of [
  [false, 'no-store'],
  [true, 'private, max-age=31536000, immutable'],
] as const) {
  test(`serves the shell with ${expected}`, { timeout: fixtureTimeoutMs }, async (t) => {
    const { root, start } = serverFixture(t);
    fs.writeFileSync(path.join(root, 'index.html'), 'shell');
    const { waitForUrl } = start({
      shell: { directory: root, entryPoint: 'index.html', immutable },
    });
    const response = await fetch(await waitForUrl());
    assert.equal(await response.text(), 'shell');
    assert.equal(response.headers.get('cache-control'), expected);
  });
}

for (const invalid of [false, true]) {
  test(
    invalid
      ? 'rejects remote server URLs and closes the adapter'
      : 'serves a custom fixture and calls adapter cleanup on termination',
    { timeout: fixtureTimeoutMs },
    async (t) => {
      const { root, start } = serverFixture(t);
      const { child, closed, waitForUrl } = start(
        { server: fileURLToPath(new URL('./fixtures/custom-server.js', import.meta.url)) },
        invalid ? { INVALID_SERVER_URL: 'https://example.com/' } : {},
      );
      let errors = '';
      child.stderr?.on('data', (chunk) => {
        errors += chunk;
      });
      if (!invalid) {
        const url = await waitForUrl();
        assert.equal(new URL(url).pathname, '/fixture/');
        assert.equal(await (await fetch(url)).text(), 'custom fixture');
        child.kill('SIGTERM');
      }
      const [code] = await closed;
      assert.equal(code, invalid ? 1 : 0, errors);
      if (invalid) assert.match(errors, /127\.0\.0\.1 with an explicit port/);
      assert.equal(fs.readFileSync(path.join(root, 'closed'), 'utf8'), 'yes');
    },
  );
}
