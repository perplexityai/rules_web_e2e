import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

import { runContext } from './run-context.js';
import type { ServerAdapter, ServerContext } from './server-types.js';
import { serveDirectory } from './static-server.js';

// The launcher waits on this descriptor for the URL.
const READY = 3;
const run = runContext();
const context: ServerContext = {
  root: process.cwd(),
  inputs: run.inputs,
  cache: run.cache,
  host: '127.0.0.1',
};
const server = run.shell
  ? await serveDirectory(run.shell.directory, run.shell.entryPoint, !run.chromium, {
      immutable: run.shell.immutable,
    })
  : await (async () => {
      const { default: start } = (await import(pathToFileURL(run.server!).href)) as {
        default: ServerAdapter;
      };
      return start(context);
    })();

try {
  const url = new URL(server.url);
  if (
    url.protocol !== 'http:' ||
    url.hostname !== context.host ||
    !url.port ||
    url.username ||
    url.password
  )
    throw new Error('Server adapter must return an HTTP URL on 127.0.0.1 with an explicit port');
  fs.writeSync(READY, url.href);
  fs.closeSync(READY);
} catch (error) {
  await server.close();
  throw error;
}
let stopping = false;
for (const signal of ['SIGINT', 'SIGTERM'] as const)
  process.once(signal, () => {
    if (stopping) return;
    stopping = true;
    void Promise.resolve(server.close()).then(() => process.exit());
  });
