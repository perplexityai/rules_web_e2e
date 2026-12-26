import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { resolveWorkspaceRunfilesDir, runSnapshotUpdate } from './snapshot-update.js';

function makeRunner(dir: string, script: string): string {
  const file = path.join(dir, 'runner.mjs');
  fs.writeFileSync(file, `#!/usr/bin/env node\n${script}\n`, { mode: 0o755 });
  return file;
}

test('runSnapshotUpdate merges captured snapshots while preserving unselected files', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'snapshot-update-test-'));
  try {
    const workspace = path.join(root, 'ws');
    const existingDir = path.join(workspace, 'pkg/snapshots/default/spec.js-snapshots');
    fs.mkdirSync(existingDir, { recursive: true });
    fs.writeFileSync(path.join(existingDir, 'keep.txt'), 'keep');
    fs.writeFileSync(path.join(existingDir, 'change.txt'), 'old');

    const runner = makeRunner(
      root,
      `
import fs from 'node:fs';
import path from 'node:path';
const args = process.argv.slice(2);
if (!args.includes('--export-snapshots')) process.exit(2);
const grepIndex = args.indexOf('--grep');
if (grepIndex === -1 || args[grepIndex + 1] !== 'only-change') process.exit(3);
if (process.env.VRT_SNAPSHOT_REFRESH !== 'r2') process.exit(4);
const out = path.join(process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT, 'artifacts/snapshots/default/spec.js-snapshots');
fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'change.txt'), 'new');
`,
    );

    const status = runSnapshotUpdate({
      argv: [],
      runner,
      config: { args: ['--workers=1'], filter: 'only-change', refresh: 'r2' },
      workspace,
      snapshotRelative: 'pkg/snapshots',
      env: process.env,
    });
    assert.equal(status, 0);
    assert.equal(fs.readFileSync(path.join(existingDir, 'keep.txt'), 'utf8'), 'keep');
    assert.equal(fs.readFileSync(path.join(existingDir, 'change.txt'), 'utf8'), 'new');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('runSnapshotUpdate fails without modifying workspace on runner failure or empty capture', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'snapshot-update-fail-'));
  try {
    const workspace = path.join(root, 'ws');
    const existingDir = path.join(workspace, 'snapshots');
    fs.mkdirSync(existingDir, { recursive: true });
    fs.writeFileSync(path.join(existingDir, 'a.txt'), 'before');

    const failingRunner = makeRunner(root, 'process.exit(1);');
    const status = runSnapshotUpdate({
      argv: [],
      runner: failingRunner,
      config: { args: [], filter: '', refresh: '' },
      workspace,
      snapshotRelative: 'snapshots',
      env: process.env,
    });
    assert.equal(status, 1);
    assert.equal(fs.readFileSync(path.join(existingDir, 'a.txt'), 'utf8'), 'before');

    const emptyRunner = makeRunner(
      root,
      `
import fs from 'node:fs';
import path from 'node:path';
fs.mkdirSync(path.join(process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT, 'artifacts/snapshots'), { recursive: true });
`,
    );
    assert.throws(
      () =>
        runSnapshotUpdate({
          argv: [],
          runner: emptyRunner,
          config: { args: [], filter: '', refresh: '' },
          workspace,
          snapshotRelative: 'snapshots',
          env: process.env,
        }),
      /no snapshots/i,
    );
    assert.equal(fs.readFileSync(path.join(existingDir, 'a.txt'), 'utf8'), 'before');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('runSnapshotUpdate rejects concurrent edits during capture and positional CLI args', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'snapshot-update-conflict-'));
  try {
    const workspace = path.join(root, 'ws');
    const existingDir = path.join(workspace, 'snapshots');
    fs.mkdirSync(existingDir, { recursive: true });
    const targetFile = path.join(existingDir, 'a.txt');
    fs.writeFileSync(targetFile, 'before');

    const mutatingRunner = makeRunner(
      root,
      `
import fs from 'node:fs';
import path from 'node:path';
fs.writeFileSync(${JSON.stringify(targetFile)}, 'edited-concurrently');
const out = path.join(process.env.VRT_SNAPSHOT_CAPTURE_OUTPUT, 'artifacts/snapshots');
fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'a.txt'), 'captured');
`,
    );

    assert.throws(
      () =>
        runSnapshotUpdate({
          argv: [],
          runner: mutatingRunner,
          config: { args: [], filter: '', refresh: '' },
          workspace,
          snapshotRelative: 'snapshots',
          env: process.env,
        }),
      /changed during capture/i,
    );
    assert.equal(fs.readFileSync(targetFile, 'utf8'), 'edited-concurrently');

    assert.throws(
      () =>
        runSnapshotUpdate({
          argv: ['--grep', 'foo'],
          runner: mutatingRunner,
          config: { args: [], filter: '', refresh: '' },
          workspace,
          snapshotRelative: 'snapshots',
          env: process.env,
        }),
      /snapshot_filter/i,
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('resolveWorkspaceRunfilesDir derives workspace root from runner rlocationpath', () => {
  assert.equal(
    resolveWorkspaceRunfilesDir('/tmp/runfiles', '_main/pkg/app_snapshot_runner'),
    '/tmp/runfiles/_main',
  );
  assert.equal(
    resolveWorkspaceRunfilesDir('/tmp/runfiles', 'custom_workspace/pkg/app_snapshot_runner'),
    '/tmp/runfiles/custom_workspace',
  );
  assert.throws(() => resolveWorkspaceRunfilesDir('/tmp/runfiles', '../escape/runner'), /Invalid/);
  assert.throws(() => resolveWorkspaceRunfilesDir('/tmp/runfiles', '/leading/slash'), /Invalid/);
});
