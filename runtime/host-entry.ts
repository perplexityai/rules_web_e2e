// Host browser tests start under rules_js, whose Node wrapper keeps specs inside
// runfiles. Hand the same process to the launcher, which owns everything after.
import path from 'node:path';

function required(name: string) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}; run this browser target through Bazel`);
  return value;
}

const runfiles = path.resolve(process.env.RUNFILES_DIR || required('JS_BINARY__RUNFILES'));
const launcher = path.join(runfiles, required('VRT_LAUNCHER'));
if (!process.execve)
  throw new Error(`Node ${process.version} lacks process.execve; use Node 22.15+ or 23.11+`);
process.execve(
  launcher,
  [
    launcher,
    'launch',
    `--job=${required('VRT_JOB')}`,
    `--runfiles=${runfiles}`,
    `--node=${required('JS_BINARY__NODE_WRAPPER')}`,
    '--',
    ...process.argv.slice(2),
  ],
  process.env,
);
