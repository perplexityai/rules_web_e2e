import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { baselineDestination, baselineHashes, withBaselineUpdate } from './baselines.js';

export interface SnapshotUpdateConfig {
  args: string[];
  filter: string;
  refresh: string;
}

export interface SnapshotUpdateOptions {
  argv: string[];
  runner: string;
  config: SnapshotUpdateConfig;
  workspace: string;
  snapshotRelative: string;
  env: NodeJS.ProcessEnv;
  cwd?: string;
}

function collectRelativeFiles(directory: string, prefix = ''): string[] {
  if (!fs.existsSync(directory)) return [];
  const files: string[] = [];
  for (const entry of fs
    .readdirSync(directory, { withFileTypes: true })
    .sort((a, b) => a.name.localeCompare(b.name))) {
    const relative = prefix ? path.join(prefix, entry.name) : entry.name;
    const full = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      files.push(...collectRelativeFiles(full, relative));
    } else if (entry.isFile()) {
      files.push(relative);
    }
  }
  return files;
}

function copyMergedSnapshots(sourceDir: string, destinationDir: string, files: string[]) {
  fs.mkdirSync(destinationDir, { recursive: true });
  for (const relative of files) {
    const target = path.join(destinationDir, relative);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.copyFileSync(path.join(sourceDir, relative), target);
  }
}

export function resolveWorkspaceRunfilesDir(runfiles: string, runnerRlocationPath: string): string {
  const workspaceName = runnerRlocationPath.split('/')[0];
  if (!workspaceName || workspaceName === '.' || workspaceName === '..') {
    throw new Error(`Invalid runner rlocationpath: ${runnerRlocationPath}`);
  }
  return path.join(runfiles, workspaceName);
}

export function runSnapshotUpdate(options: SnapshotUpdateOptions): number {
  if (options.argv.length > 0) {
    throw new Error(
      'Snapshot selection is a build input; use --@rules_web_e2e//:snapshot_filter or target args',
    );
  }
  const destination = baselineDestination(options.workspace, options.snapshotRelative);
  const before = baselineHashes(destination, false, true);
  const captureDir = fs.mkdtempSync(path.join(os.tmpdir(), 'vrt-snapshot-update-'));
  try {
    const args = [
      '--export-snapshots',
      ...options.config.args,
      ...(options.config.filter ? ['--grep', options.config.filter] : []),
    ];
    const env: NodeJS.ProcessEnv = {
      ...options.env,
      VRT_SNAPSHOT_CAPTURE_OUTPUT: captureDir,
    };
    if (options.config.refresh) {
      env.VRT_SNAPSHOT_REFRESH = options.config.refresh;
    }
    const result = spawnSync(options.runner, args, {
      cwd: options.cwd,
      stdio: 'inherit',
      env,
    });
    if (result.error) throw result.error;
    if (result.status !== 0) return result.status ?? 1;

    const capturedDir = path.join(captureDir, 'artifacts', 'snapshots');
    const capturedFiles = collectRelativeFiles(capturedDir);
    if (capturedFiles.length === 0) {
      throw new Error('Capture produced no snapshots');
    }
    withBaselineUpdate(
      destination,
      before,
      () => copyMergedSnapshots(capturedDir, destination, capturedFiles),
      true,
    );
    return 0;
  } finally {
    fs.rmSync(captureDir, { recursive: true, force: true });
  }
}
