import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test, type TestContext } from 'node:test';
import { fileURLToPath } from 'node:url';

const fixtureTimeoutMs = 3_000;

function serverFixture(t: TestContext) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-server-'));
  let stop: (() => Promise<void>) | undefined;
  t.after(async () => {
    try {
      await stop?.();
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  });
  function start(env: NodeJS.ProcessEnv) {
    const server = spawn(
      process.env.JS_BINARY__NODE_BINARY || process.execPath,
      [fileURLToPath(new URL('./server.js', import.meta.url))],
      {
        cwd: env.VRT_CUSTOM_SERVER ? root : undefined,
        stdio: ['ignore', 'ignore', env.INVALID_SERVER_URL ? 'pipe' : 'inherit', 'ipc'],
        env,
      },
    );
    const closed = once(server, 'close');
    stop = async () => {
      server.kill('SIGKILL');
      await closed;
    };
    const waitForUrl = () =>
      Promise.race([
        once(server, 'message').then(([message]) => (message as { url: string }).url),
        closed.then(([code, signal]) => {
          throw new Error(`Server exited before reporting its URL: ${signal ?? code}`);
        }),
      ]);
    return { child: server, closed, waitForUrl };
  }
  return { root, start };
}

for (const [mode, host, expectedSvgCacheControl] of [
  ['visual', '0', 'private, max-age=3600'],
  ['visual', '1', 'no-store'],
  ['visual-spec', '0', 'no-store'],
  ['component', '0', 'no-store'],
] as const) {
  test(
    `${mode} shell (host=${host}) caches only isolated gallery SVGs`,
    { timeout: fixtureTimeoutMs },
    async (t) => {
      const { root, start } = serverFixture(t);
      for (const file of ['index.html', 'bundle.js', 'icons.svg', 'photo.png']) {
        fs.writeFileSync(path.join(root, file), '');
      }
      const { waitForUrl } = start({ VRT_SHELL: root, VRT_MODE: mode, VRT_HOST_EXECUTION: host });
      const url = await waitForUrl();
      async function cacheControl(file: string) {
        const response = await fetch(new URL(file, url));
        assert.equal(response.status, 200);
        return response.headers.get('cache-control');
      }
      assert.equal(await cacheControl('icons.svg'), expectedSvgCacheControl);
      assert.equal(await cacheControl('photo.png'), 'no-store');
      assert.equal(await cacheControl('bundle.js'), 'no-store');
      assert.equal(await cacheControl('index.html'), 'no-store');
    },
  );
}

for (const invalid of [false, true]) {
  test(
    invalid
      ? 'rejects remote server URLs and closes the adapter'
      : 'serves a custom fixture and calls adapter cleanup on termination',
    { timeout: fixtureTimeoutMs },
    async (t) => {
      const { root, start } = serverFixture(t);
      const { child, closed, waitForUrl } = start({
        VRT_CUSTOM_SERVER: fileURLToPath(new URL('./fixtures/custom-server.js', import.meta.url)),
        VRT_INPUTS: root,
        VRT_CACHE: root,
        ...(invalid ? { INVALID_SERVER_URL: 'https://example.com/' } : {}),
      });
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
