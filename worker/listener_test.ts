import assert from 'node:assert/strict';
import type { ChildProcess } from 'node:child_process';
import { channel } from 'node:diagnostics_channel';
import { once } from 'node:events';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { test, type TestContext } from 'node:test';

import { supervise } from './supervisor.js';

const node = fs.realpathSync(process.env.JS_BINARY__NODE_BINARY || process.execPath);

async function fixture(t: TestContext, program: string) {
  const root = fs.mkdtempSync(path.join(process.env.TEST_TMPDIR || os.tmpdir(), 'listener-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const server = net.createServer((socket) => socket.end());
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const port = (server.address() as net.AddressInfo).port;
  await new Promise<void>((resolve) => server.close(() => resolve()));
  const worker = path.join(root, 'worker');
  fs.writeFileSync(worker, '#!' + node + '\n' + program, { mode: 0o755 });
  return { worker, root, port, server };
}

test('a different listener binding after worker spawn never authorizes the command', async (t) => {
  const { worker, root, port, server } = await fixture(t, 'setInterval(() => {}, 1000)');
  // Bind only after the supervisor's initial port check has succeeded.
  const processes = channel('child_process');
  let pid: number | undefined;
  const observe = (event: unknown) => {
    const child = (event as { process: ChildProcess }).process;
    child.once('spawn', () => {
      if (child.spawnfile !== worker) return;
      pid = child.pid;
      server.listen(port, '127.0.0.1');
    });
  };
  processes.subscribe(observe);
  t.after(() => {
    processes.unsubscribe(observe);
    server.close();
  });
  let launched = false;
  await assert.rejects(
    supervise(
      worker,
      () => {
        launched = true;
        return [node, '-e', 'process.exit(29)'];
      },
      root,
      port,
      10,
    ),
    (error: Error) => {
      assert(pid);
      assert(error.message.includes('127.0.0.1:' + port));
      assert(error.message.includes('worker PID ' + pid));
      assert(error.message.includes('listener PID ' + process.pid));
      return true;
    },
  );
  assert.equal(launched, false);
});

test('a wrapper can delegate the listener to a child', async (t) => {
  const { worker, root, port } = await fixture(
    t,
    `
const address = process.argv.find(arg => arg.startsWith('--listen='));
const port = Number(address.split(':')[1]);
require('node:child_process').spawn(process.execPath, ['-e',
  "require('node:net').createServer(socket => socket.end()).listen(" + port + ", '127.0.0.1')"
], { stdio: 'inherit' });
`,
  );
  assert.equal(await supervise(worker, () => [node, '-e', 'process.exit(23)'], root, port, 10), 23);
});
