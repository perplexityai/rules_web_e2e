import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

import { browserRuntime, type BrowserRuntime } from './browser-runtime.js';

const runtime: BrowserRuntime = {
  root: 'runtime',
  node: 'bin/node',
  executable: 'chromium/chrome',
  libraryDirs: ['lib', 'usr/lib'],
  fontconfig: 'etc/fonts',
  arch: process.arch as 'x64' | 'arm64',
};

function stage() {
  const inputs = fs.mkdtempSync(path.join(os.tmpdir(), 'browser-runtime-'));
  const root = path.join(inputs, 'runtime');
  for (const directory of ['bin', 'chromium', 'lib', 'usr/lib', 'etc/fonts'])
    fs.mkdirSync(path.join(root, directory), { recursive: true });
  for (const file of ['bin/node', 'chromium/chrome']) fs.writeFileSync(path.join(root, file), '');
  return { inputs, root };
}

test('missing declared runtime entries fail closed', { skip: process.platform !== 'linux' }, () => {
  for (const [field, relative] of [
    ['node', 'bin/node'],
    ['executable', 'chromium/chrome'],
    ['library_dirs', 'usr/lib'],
    ['fontconfig', 'etc/fonts'],
  ]) {
    const { inputs, root } = stage();
    try {
      assert.equal(browserRuntime(inputs, runtime).node, path.join(root, 'bin/node'));
      fs.rmSync(path.join(root, relative), { recursive: true });
      assert.throws(
        () => browserRuntime(inputs, runtime),
        new Error(`Browser runtime ${field} is missing from its declared root: ${relative}`),
      );
    } finally {
      fs.rmSync(inputs, { recursive: true, force: true });
    }
  }
});
