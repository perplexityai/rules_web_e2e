import fs from 'node:fs';

/** Settings the launcher writes for the generated config and the server entry. */
export interface RunContext {
  version: 1;
  mode: 'component' | 'e2e' | 'process' | 'visual' | 'visual-spec';
  inputs: string;
  outputs: string;
  cache: string;
  testRoot: string;
  discoveryRoot: string;
  testFiles: string[];
  modules: string[];
  playwrightPackage: string;
  playwrightCore: string;
  config: string | null;
  matching: string | null;
  server: string | null;
  shell: { directory: string; entryPoint: string; immutable: boolean } | null;
  /** The declared browser; null when the target tests a host browser. */
  chromium: string | null;
  chromiumSandbox: boolean;
  appUrl: string | null;
  discover: boolean;
  catalog: string | null;
  update: boolean;
  baselines: string | null;
  exportSnapshots: boolean;
  snapshots: string | null;
  hash: { directory: string | null; output: string } | null;
}

export function runContext(): RunContext {
  const file = process.env.VRT_RUN;
  if (!file) throw new Error('Missing VRT_RUN; run the browser target through Bazel');
  const context = JSON.parse(fs.readFileSync(file, 'utf8')) as RunContext;
  if (context.version !== 1) throw new Error(`Unsupported run context: ${context.version}`);
  return context;
}
