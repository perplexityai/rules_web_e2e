import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

import { applyCapture } from './capture-result.js';

test('an empty capture preserves baselines and a complete one replaces them', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-result-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const remote = path.join(root, 'remote');
  const workspace = path.join(root, 'workspace');
  fs.mkdirSync(path.join(remote, 'artifacts'), { recursive: true });
  fs.mkdirSync(path.join(remote, 'artifacts/reference'), { recursive: true });
  fs.mkdirSync(path.join(workspace, 'screenshots'), { recursive: true });
  fs.writeFileSync(path.join(workspace, 'screenshots/old.png'), 'keep');
  fs.writeFileSync(
    path.join(remote, 'artifacts/baseline-before.json'),
    JSON.stringify({
      hashes: {
        'old.png': createHash('sha256').update('keep').digest('hex'),
      },
    }),
  );
  const update = {
    workspace,
    baselineRelative: 'screenshots',
    write: () => {
      // External writer seam. Real bazel-lib writer is exercised by the source-update integration test.
      fs.rmSync(path.join(workspace, 'screenshots'), { recursive: true });
      fs.cpSync(path.join(remote, 'artifacts/reference'), path.join(workspace, 'screenshots'), {
        recursive: true,
      });
    },
  };
  assert.throws(() => applyCapture(remote, update), /no screenshots/);
  assert.equal(fs.readFileSync(path.join(workspace, 'screenshots/old.png'), 'utf8'), 'keep');
  fs.writeFileSync(path.join(remote, 'artifacts/reference/new.png'), 'complete');
  applyCapture(remote, update);
  assert.deepEqual(fs.readdirSync(path.join(workspace, 'screenshots')), ['new.png']);
  assert.equal(fs.readFileSync(path.join(workspace, 'screenshots/new.png'), 'utf8'), 'complete');
});

test('edits made during capture are not overwritten by the result consumer', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-edit-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const remote = path.join(root, 'remote');
  const workspace = path.join(root, 'workspace');
  const destination = path.join(workspace, 'screenshots');
  fs.mkdirSync(path.join(remote, 'artifacts/reference'), { recursive: true });
  fs.mkdirSync(destination, { recursive: true });
  fs.writeFileSync(path.join(destination, 'old.png'), 'before capture');
  const before = createHash('sha256').update('before capture').digest('hex');
  fs.writeFileSync(
    path.join(remote, 'artifacts/baseline-before.json'),
    JSON.stringify({ hashes: { 'old.png': before } }),
  );
  fs.writeFileSync(path.join(remote, 'artifacts/reference/new.png'), 'new capture');

  fs.writeFileSync(path.join(destination, 'old.png'), 'edited during capture');
  assert.throws(
    () =>
      applyCapture(remote, {
        workspace,
        baselineRelative: 'screenshots',
        write: () => assert.fail('writer ran'),
      }),
    /changed during capture/,
  );
  assert.equal(fs.readFileSync(path.join(destination, 'old.png'), 'utf8'), 'edited during capture');
  assert.equal(fs.existsSync(path.join(destination, 'new.png')), false);
});

test('a concurrent update cannot write into a locked baseline directory', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-lock-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const remote = path.join(root, 'remote');
  const workspace = path.join(root, 'workspace');
  const destination = path.join(workspace, 'screenshots');
  fs.mkdirSync(path.join(remote, 'artifacts/reference'), { recursive: true });
  fs.mkdirSync(destination, { recursive: true });
  fs.writeFileSync(
    path.join(remote, 'artifacts/baseline-before.json'),
    JSON.stringify({ hashes: {} }),
  );
  fs.writeFileSync(path.join(remote, 'artifacts/reference/new.png'), 'new capture');
  fs.mkdirSync(destination + '.vrt-update.lock');

  assert.throws(
    () =>
      applyCapture(remote, {
        workspace,
        baselineRelative: 'screenshots',
        write: () => assert.fail('writer ran'),
      }),
    /already updating/,
  );
  assert.equal(fs.existsSync(path.join(destination, 'new.png')), false);
});
