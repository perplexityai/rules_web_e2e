import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

import { pinnedChromium } from './pinned-chromium.js';

const X86_64 = 62;
const AARCH64 = 183;

function elf(file: string, machine: number) {
  const header = Buffer.alloc(64);
  header.writeUInt32BE(0x7f454c46, 0);
  header[4] = 2;
  header[5] = 1;
  header.writeUInt16LE(machine, 18);
  fs.writeFileSync(file, header);
}

function runtime() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pinned-chromium-'));
  for (const dir of ['chromium/locales', 'lib'])
    fs.mkdirSync(path.join(root, dir), { recursive: true });
  elf(path.join(root, 'chromium/chrome-headless-shell'), X86_64);
  fs.writeFileSync(path.join(root, 'chromium/icudtl.dat'), 'icu');
  // A bundle entry named like a launcher script must stay a link to the bundle.
  fs.writeFileSync(path.join(root, 'chromium/launch-chromium'), 'bundle');
  elf(path.join(root, 'lib/ld-linux-x86-64.so.2'), X86_64);
  return {
    label: '@@//runtime:browser',
    root,
    executable: path.join(root, 'chromium/chrome-headless-shell'),
    loader: 'lib/ld-linux-x86-64.so.2',
    libraryDirs: ['lib'],
    directory: path.join(root, 'launcher'),
  };
}

test('the launcher runs a loader copy beside links to every bundle file', () => {
  const options = runtime();
  const launcher = pinnedChromium(options);
  const { directory, root } = options;
  const linked = path.join(directory, 'bundle');
  for (const entry of ['chrome-headless-shell', 'icudtl.dat', 'launch-chromium', 'locales'])
    assert.equal(fs.readlinkSync(path.join(linked, entry)), path.join(root, 'chromium', entry));
  assert.equal(fs.readFileSync(path.join(root, 'chromium/launch-chromium'), 'utf8'), 'bundle');
  const loader = path.join(linked, 'ld-linux-x86-64.so.2');
  assert.equal(fs.lstatSync(loader).isFile(), true);
  assert.deepEqual(fs.readFileSync(loader), fs.readFileSync(path.join(root, options.loader)));
  const script = fs.readFileSync(launcher, 'utf8');
  assert.ok(script.includes(`exec '${loader}' '--library-path' '${path.join(root, 'lib')}' `));
  assert.ok(script.includes(`'--browser-subprocess-path=${launcher}'`));
  assert.ok(script.includes(`'--zygote-cmd-prefix=${path.join(directory, 'launch-zygote')}'`));
});

test('a wrong loader names the browser_runtime and its attribute', () => {
  const cases: [string, (root: string) => void, RegExp][] = [
    ['missing', (root) => fs.rmSync(path.join(root, 'lib/ld-linux-x86-64.so.2')), /does not exist/],
    [
      'directory',
      (root) => {
        fs.rmSync(path.join(root, 'lib/ld-linux-x86-64.so.2'));
        fs.mkdirSync(path.join(root, 'lib/ld-linux-x86-64.so.2'));
      },
      /is not a file/,
    ],
    [
      'not ELF',
      (root) => fs.writeFileSync(path.join(root, 'lib/ld-linux-x86-64.so.2'), '#!'),
      /is not an ELF file/,
    ],
    [
      'other arch',
      (root) => elf(path.join(root, 'lib/ld-linux-x86-64.so.2'), AARCH64),
      /different architecture/,
    ],
  ];
  for (const [name, breakLoader, problem] of cases) {
    const options = runtime();
    breakLoader(options.root);
    assert.throws(
      () => pinnedChromium(options),
      (error: Error) =>
        error.message.startsWith(
          'browser_runtime @@//runtime:browser: loader "lib/ld-linux-x86-64.so.2" ',
        ) && problem.test(error.message),
      name,
    );
    assert.equal(fs.existsSync(options.directory), false, name);
  }
});
