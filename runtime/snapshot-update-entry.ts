import fs from 'node:fs';
import path from 'node:path';

import {
  resolveWorkspaceRunfilesDir,
  runSnapshotUpdate,
  type SnapshotUpdateConfig,
} from './snapshot-update.js';

function required(name: string) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}`);
  return value;
}

try {
  const runfiles = process.env.RUNFILES_DIR || required('JS_BINARY__RUNFILES');
  const workspace = fs.realpathSync(required('BUILD_WORKSPACE_DIRECTORY'));
  const runnerRel = required('VRT_SNAPSHOT_RUNNER');
  const runner = path.join(runfiles, runnerRel);
  const configPath = path.join(runfiles, required('VRT_SNAPSHOT_CONFIG'));
  const config = JSON.parse(fs.readFileSync(configPath, 'utf8')) as SnapshotUpdateConfig;
  process.exitCode = runSnapshotUpdate({
    argv: process.argv.slice(2),
    runner,
    config,
    workspace,
    snapshotRelative: required('VRT_SNAPSHOT_RELATIVE'),
    env: process.env,
    cwd: resolveWorkspaceRunfilesDir(runfiles, runnerRel),
  });
} catch (error) {
  console.error(error);
  process.exitCode = 1;
}
