import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

import { browserRuntime, workerLibraryPath, type BrowserRuntime } from './browser-runtime.js';

test(
  'declared browser resolution refuses host fallback and escaping files',
  {
    skip: process.platform !== 'linux',
  },
  () => {
    const inputs = fs.mkdtempSync(path.join(os.tmpdir(), 'browser-runtime-'));
    const root = path.join(inputs, 'runtime');
    fs.mkdirSync(root);
    for (const file of ['node', 'chrome']) fs.writeFileSync(path.join(root, file), '');
    for (const directory of ['lib', 'fonts']) fs.mkdirSync(path.join(root, directory));
    const runtime: BrowserRuntime = {
      root: 'runtime',
      node: 'node',
      executable: 'chrome',
      libraryDirs: ['lib'],
      fontconfig: 'fonts',
      arch: process.arch as 'x64' | 'arm64',
    };
    try {
      assert.deepEqual(browserRuntime(inputs, runtime), {
        node: path.join(root, 'node'),
        env: {
          VRT_CHROMIUM_EXECUTABLE: path.join(root, 'chrome'),
          LD_LIBRARY_PATH: workerLibraryPath + path.delimiter + path.join(root, 'lib'),
          FONTCONFIG_PATH: path.join(root, 'fonts'),
        },
      });
      assert.throws(() => browserRuntime(inputs, { ...runtime, executable: 'missing' }), /ENOENT/);
      assert.throws(
        () => browserRuntime(inputs, { ...runtime, executable: '../chrome' }),
        /Invalid browser runtime path/,
      );
      fs.symlinkSync(process.execPath, path.join(root, 'host'));
      assert.throws(
        () => browserRuntime(inputs, { ...runtime, executable: 'host' }),
        /escapes declared root/,
      );
      const hostBrowser = browserRuntime(inputs, { ...runtime, executable: 'host' }, true).env
        .VRT_CHROMIUM_EXECUTABLE;
      assert.equal(fs.statSync(hostBrowser).ino, fs.statSync(process.execPath).ino);
      assert.throws(
        () =>
          browserRuntime(inputs, { ...runtime, arch: process.arch === 'x64' ? 'arm64' : 'x64' }),
        /select a matching execution platform/,
      );
    } finally {
      fs.rmSync(inputs, { recursive: true, force: true });
    }
  },
);

test(
  'linux-sandbox per-file symlinks into a shared backing tree are allowed while escapes fail',
  {
    skip: process.platform !== 'linux',
  },
  () => {
    const temp = fs.realpathSync(
      fs.mkdtempSync(path.join(os.tmpdir(), 'browser-runtime-sandbox-')),
    );
    const execroot = path.join(temp, 'execroot', 'browser');
    const sandboxInputs = path.join(temp, 'sandbox', 'runfiles');
    const sandboxRoot = path.join(sandboxInputs, 'browser');
    for (const dir of [
      path.join(execroot, 'bin'),
      path.join(execroot, 'chromium'),
      path.join(execroot, 'lib'),
      path.join(execroot, 'etc', 'fonts'),
      path.join(sandboxRoot, 'bin'),
      path.join(sandboxRoot, 'chromium'),
      path.join(sandboxRoot, 'lib'),
      path.join(sandboxRoot, 'etc', 'fonts'),
    ])
      fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(execroot, 'bin', 'node'), '');
    fs.writeFileSync(path.join(execroot, 'chromium', 'chrome'), '');
    fs.symlinkSync(path.join(execroot, 'bin', 'node'), path.join(sandboxRoot, 'bin', 'node'));
    fs.symlinkSync(
      path.join(execroot, 'chromium', 'chrome'),
      path.join(sandboxRoot, 'chromium', 'chrome'),
    );
    const runtime: BrowserRuntime = {
      root: 'browser',
      node: 'bin/node',
      executable: 'chromium/chrome',
      libraryDirs: ['lib'],
      fontconfig: 'etc/fonts',
      arch: process.arch as 'x64' | 'arm64',
    };
    try {
      assert.deepEqual(browserRuntime(sandboxInputs, runtime), {
        node: path.join(execroot, 'bin', 'node'),
        env: {
          VRT_CHROMIUM_EXECUTABLE: path.join(execroot, 'chromium', 'chrome'),
          LD_LIBRARY_PATH: workerLibraryPath + path.delimiter + path.join(sandboxRoot, 'lib'),
          FONTCONFIG_PATH: path.join(sandboxRoot, 'etc', 'fonts'),
        },
      });
      assert.throws(
        () => browserRuntime(sandboxInputs, { ...runtime, executable: '../escape' }),
        /Invalid browser runtime path/,
      );
      fs.symlinkSync(process.execPath, path.join(sandboxRoot, 'chromium', 'host'));
      assert.throws(
        () => browserRuntime(sandboxInputs, { ...runtime, executable: 'chromium/host' }),
        /escapes declared root/,
      );
      fs.symlinkSync(process.execPath, path.join(execroot, 'chromium', 'escaped'));
      fs.symlinkSync(
        path.join(execroot, 'chromium', 'escaped'),
        path.join(sandboxRoot, 'chromium', 'escaped'),
      );
      assert.throws(
        () => browserRuntime(sandboxInputs, { ...runtime, executable: 'chromium/escaped' }),
        /escapes declared root/,
      );
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);
