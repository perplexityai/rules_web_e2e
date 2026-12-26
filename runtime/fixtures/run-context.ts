import fs from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import type { TestContext } from 'node:test';

import type { RunContext } from '../run-context.js';

const require = createRequire(import.meta.url);

/** A launcher run in a temporary directory, with the environment restored afterwards. */
export function runFixture(t: TestContext) {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'run-context-'));
  const previous = { ...process.env };
  t.after(() => {
    for (const key of Object.keys(process.env)) if (!(key in previous)) delete process.env[key];
    Object.assign(process.env, previous);
    fs.rmSync(temp, { recursive: true, force: true });
  });
  const write = (name: string, content: string) => {
    const file = path.join(temp, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
    return file;
  };
  write('package.json', '{"type":"module"}');
  const use = (overrides: Partial<RunContext> = {}) => {
    const context: RunContext = {
      version: 1,
      mode: 'e2e',
      inputs: temp,
      outputs: temp,
      cache: temp,
      testRoot: temp,
      discoveryRoot: temp,
      testFiles: [path.join(temp, 'app.spec.js')],
      modules: [],
      playwrightPackage: require.resolve('@playwright/test/package.json'),
      playwrightCore: path.dirname(
        createRequire(fs.realpathSync(require.resolve('playwright/package.json'))).resolve(
          'playwright-core/package.json',
        ),
      ),
      config: null,
      matching: null,
      server: null,
      shell: null,
      chromium: null,
      chromiumSandbox: false,
      appUrl: null,
      discover: false,
      catalog: null,
      update: false,
      baselines: null,
      exportSnapshots: false,
      snapshots: null,
      hash: null,
      ...overrides,
    };
    delete process.env.VRT_APP_URL;
    if (context.appUrl) process.env.VRT_APP_URL = context.appUrl;
    process.env.VRT_OUTPUTS = context.outputs;
    process.env.VRT_RUN = write('run.json', JSON.stringify(context));
    return context;
  };
  return { temp, write, use };
}
