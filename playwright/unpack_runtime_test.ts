import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test, type TestContext } from 'node:test';
import { gzipSync } from 'node:zlib';

import { Header } from 'tar';

import { assemble as unpack, type ArchiveManifest } from './unpack_runtime.js';

// Exercise validation after native normalization, including hostile headers.
function assemble(manifest: ArchiveManifest, output: string) {
  const archives = manifest.archives.map((archive) => {
    const normalized = archive + '.normalized.tar';
    execFileSync(path.resolve(process.argv[2]), [
      '-c',
      '-f',
      normalized,
      '--format=pax',
      '-P',
      '@' + archive,
    ]);
    return normalized;
  });
  unpack({ ...manifest, archives }, output);
}

function temp(t: TestContext) {
  const root = fs.mkdtempSync(path.join(process.env.TEST_TMPDIR || os.tmpdir(), 'unpack-test-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}
type Entry = [
  string,
  string,
  ('file' | 'link' | 'hardlink' | 'executable' | 'fifo' | 'directory')?,
];
function archive(root: string, entries: Entry[], compressed = false) {
  const chunks: Buffer[] = [];
  for (const [name, content, kind] of entries) {
    const link = kind === 'link' || kind === 'hardlink';
    const data =
      link || kind === 'fifo' || kind === 'directory' ? Buffer.alloc(0) : Buffer.from(content);
    const header = new Header({
      path: name,
      size: data.length,
      mode: kind === 'executable' || kind === 'directory' ? 0o755 : 0o644,
      type:
        kind === 'link'
          ? 'SymbolicLink'
          : kind === 'hardlink'
            ? 'Link'
            : kind === 'fifo'
              ? 'FIFO'
              : kind === 'directory'
                ? 'Directory'
                : 'File',
      linkpath: link ? content : '',
    });
    header.encode();
    chunks.push(Buffer.from(header.block!), data, Buffer.alloc((512 - (data.length % 512)) % 512));
  }
  chunks.push(Buffer.alloc(1024));
  const target = path.join(root, `archive-${fs.readdirSync(root).length}.tar`);
  fs.writeFileSync(target, compressed ? gzipSync(Buffer.concat(chunks)) : Buffer.concat(chunks));
  return target;
}
test('materializes archive-root links and executable modes, including gzip', (t) => {
  const root = temp(t);
  for (const compressed of [false, true]) {
    const source = archive(
      root,
      [
        ['usr/bin/node', 'node', 'executable'],
        ['usr/lib/loader', 'loader', 'file'],
        ['bin', '/usr/bin', 'link'],
        ['lib64/loader', '/usr/lib/loader', 'link'],
        ['hard', '/usr/lib/loader', 'hardlink'],
      ],
      compressed,
    );
    const output = path.join(root, String(compressed));
    assemble({ archives: [source] }, output);
    assert.equal(fs.readFileSync(path.join(output, 'bin/node'), 'utf8'), 'node');
    assert.equal(fs.readFileSync(path.join(output, 'lib64/loader'), 'utf8'), 'loader');
    assert.equal(fs.readFileSync(path.join(output, 'hard'), 'utf8'), 'loader');
    assert.equal(fs.statSync(path.join(output, 'bin/node')).mode & 0o777, 0o755);
    assert(!fs.lstatSync(path.join(output, 'bin')).isSymbolicLink());
  }
});
test('rejects traversal, dangling links, cycles, devices and overlay whiteouts', (t) => {
  const root = temp(t);
  for (const [entry, error] of [
    [['../escape', 'bad', 'file'], /escapes/],
    [['/escape', 'bad', 'file'], /escapes/],
    [['link', '../../escape', 'link'], /escapes/],
    [['missing', '/not-in-image', 'link'], /dangling/],
    [['loop', '/', 'link'], /cycle/],
    [['usr/.wh.removed', '', 'file'], /whiteouts/],
    [['pipe', '', 'fifo'], /unsupported/],
  ] as [Entry, RegExp][]) {
    const source = archive(root, [entry]);
    assert.throws(() => assemble({ archives: [source] }, path.join(root, 'output')), error);
    fs.rmSync(path.join(root, 'output'), { recursive: true, force: true });
  }
});
test('writes only the declared output and removes its scratch tree, even on failure', (t) => {
  const root = temp(t);
  const source = archive(root, [
    ['usr/lib/x86_64/libc.so', 'libc', 'file'],
    ['usr/share/policy', 'policy', 'file'],
    ['x/y/lib', '../../usr/lib/x86_64', 'link'],
    ['x/alias', '../usr/share/policy', 'link'],
  ]);
  const output = path.join(root, 'output');
  // Scratch space outside the declared output would need a writable TMPDIR.
  const scratch = path.join(root, 'tmp');
  fs.mkdirSync(scratch, { mode: 0o500 });
  const tmpdir = process.env.TMPDIR;
  process.env.TMPDIR = scratch;
  try {
    assemble(
      { archives: [source], paths: { 'x/alias': 'policy', 'x/y/lib/libc.so': 'libc.so' } },
      output,
    );
    const dangling = archive(root, [['missing', '/not-in-image', 'link']]);
    const failed = path.join(root, 'failed');
    assert.throws(() => assemble({ archives: [dangling] }, failed), /dangling/);
    assert.deepEqual(fs.readdirSync(failed), []);
  } finally {
    process.env.TMPDIR = tmpdir;
    fs.chmodSync(scratch, 0o700);
  }
  assert.equal(fs.readFileSync(path.join(output, 'policy'), 'utf8'), 'policy');
  assert.equal(fs.readFileSync(path.join(output, 'libc.so'), 'utf8'), 'libc');
  assert.deepEqual(fs.readdirSync(output).sort(), ['libc.so', 'policy']);
});
test('a later directory entry replaces an earlier link or file', (t) => {
  const root = temp(t);
  const base = archive(root, [
    ['usr/lib/old', 'old', 'file'],
    ['lib', 'usr/lib', 'link'],
    ['etc', 'file', 'file'],
  ]);
  const layer = archive(root, [
    ['lib/', '', 'directory'],
    ['lib/new', 'new', 'file'],
    ['etc/', '', 'directory'],
    ['etc/conf', 'conf', 'file'],
  ]);
  const output = path.join(root, 'output');
  assemble({ archives: [base, layer] }, output);
  assert.deepEqual(fs.readdirSync(path.join(output, 'lib')), ['new']);
  assert.equal(fs.readFileSync(path.join(output, 'etc/conf'), 'utf8'), 'conf');
  assert.deepEqual(fs.readdirSync(path.join(output, 'usr/lib')), ['old']);
});
test('selects cross-archive links without reading declared files or unrelated cycles', (t) => {
  const root = temp(t);
  const a = archive(root, [
    ['etc/fonts/alias', '/usr/share/fonts/policy', 'link'],
    ['unrelated/loop', '/unrelated', 'link'],
  ]);
  const b = archive(root, [
    ['usr/share/fonts/policy', 'policy', 'file'],
    ['usr/bin/bash', 'shell', 'executable'],
  ]);
  const browser = path.join(root, 'not-an-extraction-input');
  const output = path.join(root, 'output');
  assemble(
    {
      archives: [a, b],
      paths: { 'etc/fonts': 'config', 'usr/bin/bash': 'bin/bash' },
      files: { [browser]: 'chromium' },
    },
    output,
  );
  assert.equal(fs.readFileSync(path.join(output, 'config/alias'), 'utf8'), 'policy');
  assert(!fs.existsSync(path.join(output, 'chromium')));
  assert.equal(fs.statSync(path.join(output, 'bin/bash')).mode & 0o777, 0o755);
  assert(!fs.existsSync(path.join(output, 'unrelated')));
});
test('selection rejects escapes, overlapping destinations, absent entries and cycles', (t) => {
  const root = temp(t);
  const source = archive(root, [
    ['node', 'binary', 'file'],
    ['loop', '/', 'link'],
  ]);
  for (const [paths, files] of [
    [{ '../escape': 'safe' }, {}],
    [{ node: '../escape' }, {}],
    [{ node: '/escape' }, {}],
    [{ node: 'bin', loop: 'bin/child' }, {}],
    [{ node: 'bin/node' }, { unused: 'bin/node' }],
    [{ missing: 'missing' }, {}],
    [{ loop: 'loop' }, {}],
  ] as [Record<string, string>, Record<string, string>][]) {
    assert.throws(() => assemble({ archives: [source], paths, files }, path.join(root, 'output')));
  }
});
test('excluded link targets stay absent and additional files cannot overwrite archives', (t) => {
  const root = temp(t);
  const source = archive(root, [
    ['fonts/keep/font', 'kept', 'file'],
    ['fonts/remove/font', 'removed', 'file'],
    ['alias', '/fonts/remove/font', 'link'],
  ]);
  const output = path.join(root, 'output');
  assemble({ archives: [source], paths: { fonts: 'fonts' }, exclude: ['fonts/remove'] }, output);
  assert.equal(fs.readFileSync(path.join(output, 'fonts/keep/font'), 'utf8'), 'kept');
  assert(!fs.existsSync(path.join(output, 'fonts/remove')));
  assert.throws(
    () =>
      assemble(
        { archives: [source], paths: { alias: 'alias' }, exclude: ['fonts/remove'] },
        path.join(root, 'bad'),
      ),
    /dangling/,
  );
  assert.throws(() => assemble({ archives: [source], exclude: ['../escape'] }, output), /relative/);
  const replacement = path.join(root, 'replacement');
  fs.writeFileSync(replacement, 'new');
  assert.throws(
    () =>
      assemble(
        {
          archives: [source],
          paths: { 'fonts/keep/font': 'node' },
          files: { [replacement]: 'node' },
        },
        output,
      ),
    /Overlapping/,
  );
  const plain = archive(root, [['node', 'old', 'file']]);
  assert.throws(
    () =>
      assemble({ archives: [plain], files: { [replacement]: 'node' } }, path.join(root, 'plain')),
    /overwrite/,
  );
});

test('bzip2 archives retain the same extraction checks', (t) => {
  const root = temp(t),
    source = path.join(root, 'fixture.tar.bz2'),
    output = path.join(root, 'output');
  fs.writeFileSync(
    source,
    Buffer.from(
      'QlpoOTFBWSZTWenZGb4AAHh7gsEQACRAAH+AAAhmRJ8AQAAACCAAdQ1PUm0TTTRpoB6nqCSp5NQ0AAAefczd0IKYASMYMMneRdQkgabD9M2ZAtJOeCRbF+Bcg2olBIxvaU0iJwgFN/B2OW9CgKzfQWpIPxdyRThQkOnZGb4=',
      'base64',
    ),
  );
  assemble({ archives: [source] }, output);
  assert.equal(fs.readFileSync(path.join(output, 'hello'), 'utf8'), 'hello\n');
});

test('native compression is detected without a filename suffix', (t) => {
  const root = temp(t);
  const source = archive(root, [['hello', 'hello', 'file']]);
  for (const compression of ['--bzip2', '--xz', '--zstd']) {
    const compressed = path.join(root, compression);
    execFileSync(path.resolve(process.argv[2]), [
      '-c',
      '-f',
      compressed,
      compression,
      '@' + source,
    ]);
    const output = path.join(root, compression + '-output');
    assemble({ archives: [compressed] }, output);
    assert.equal(fs.readFileSync(path.join(output, 'hello'), 'utf8'), 'hello');
  }
});

test('Bazel assembles a generated compressed archive and declared files', () => {
  const output = path.resolve(process.argv[3]);
  assert.equal(
    JSON.parse(fs.readFileSync(path.join(output, 'metadata.json'), 'utf8')).type,
    'module',
  );
  assert.equal(
    fs.readFileSync(path.join(output, 'extra.json'), 'utf8'),
    fs.readFileSync(path.join(output, 'metadata.json'), 'utf8'),
  );
});
