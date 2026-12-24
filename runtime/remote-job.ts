import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

export type ExecutionMode = 'actiond' | 'rbe' | 'local';

export interface RemoteJob {
  runner: string;
  env: Record<string, string>;
  args: string[];
  output: string;
  mode: 'capture' | 'test';
  execution: ExecutionMode;
  hostExecution: boolean;
}

export function parseExecutionMode(value: unknown): ExecutionMode {
  if (value === 'actiond' || value === 'rbe' || value === 'local') return value;
  throw new Error(`Unsupported browser execution mode: ${String(value)}`);
}

export function parseHostExecution(value: unknown): boolean {
  if (value === '1') return true;
  if (value === '0') return false;
  throw new Error(`Invalid VRT_HOST_EXECUTION value: ${String(value)}`);
}

export function validateRemoteJobExecution(job: Pick<RemoteJob, 'execution' | 'hostExecution'>): {
  execution: ExecutionMode;
  hostExecution: boolean;
} {
  const execution = parseExecutionMode(job.execution);
  if (typeof job.hostExecution !== 'boolean') {
    throw new Error(`Invalid browser job hostExecution: ${String(job.hostExecution)}`);
  }
  return { execution, hostExecution: job.hostExecution };
}

/** Preserve child failure reports as build outputs for the local result consumer. */
export function runRemoteJob(job: RemoteJob, node: string, environment: NodeJS.ProcessEnv = {}) {
  if (job.mode !== 'capture') throw new Error('Only capture actions need a result wrapper');
  const { execution, hostExecution } = validateRemoteJobExecution(job);
  const timeoutMs = Number(job.env.VRT_TIMEOUT_MS);
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs <= 0)
    throw new Error('Remote VRT job requires a positive VRT_TIMEOUT_MS');
  const runfiles = environment.RUNFILES_DIR || process.env.TEST_SRCDIR || process.env.RUNFILES_DIR;
  if (!runfiles) throw new Error('Browser execution requires Bazel runfiles');
  const output = path.resolve(job.output);
  const artifacts = path.join(output, 'artifacts');
  fs.mkdirSync(artifacts, { recursive: true });
  const result = spawnSync(node, [path.resolve(job.runner), ...job.args, '--update'], {
    // Galleries can run discovery and comparison separately. Bound both phases
    // even if the runner's own timeout cannot reap a stuck child.
    timeout: timeoutMs * 2 + Math.max(1000, Math.ceil(timeoutMs / 10)),
    killSignal: 'SIGKILL',
    env: {
      ...process.env,
      ...job.env,
      ...environment,
      RUNFILES_DIR: runfiles,
      RUNFILES_MANIFEST_FILE: '',
      JS_BINARY__NODE_BINARY: node,
      TEST_UNDECLARED_OUTPUTS_DIR: artifacts,
      VRT_CAPTURE_OUTPUT: path.join(artifacts, 'reference'),
      VRT_EXECUTION: execution,
      VRT_HOST_EXECUTION: hostExecution ? '1' : '0',
    },
    stdio: 'inherit',
  });
  if (result.error) console.error(result.error);
  // Return a successful build action even when tests fail, so Bazel downloads
  // their reports and screenshots. The update command checks this status before changing baselines.
  fs.writeFileSync(
    path.join(output, 'result.json'),
    JSON.stringify({
      schemaVersion: 1,
      mode: job.mode,
      exitCode: result.status ?? 1,
    }),
  );
}
