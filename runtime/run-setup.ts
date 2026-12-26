import fs from 'node:fs';
import path from 'node:path';

import type { FullConfig } from '@playwright/test';

import { baselineHashes } from './baselines.js';
import { chromium } from './playwright-test.js';
import { runContext } from './run-context.js';
import { validateChromiumVersion } from './versions.js';

/** Check the browser Playwright actually selects, including native project options. */
async function checkBrowsers(config: FullConfig, core: string) {
  const registry = JSON.parse(fs.readFileSync(path.join(core, 'browsers.json'), 'utf8'));
  const checked = new Set<string>();
  for (const project of config.projects) {
    const { launchOptions, headless, channel } = project.use;
    const options = {
      ...launchOptions,
      ...(headless !== undefined ? { headless } : {}),
      ...(channel !== undefined ? { channel } : {}),
    };
    const key = JSON.stringify(options);
    if (checked.has(key)) continue;
    checked.add(key);
    const browser = await chromium.launch(options);
    try {
      validateChromiumVersion(registry, browser.version());
    } finally {
      await browser.close();
    }
  }
}

export default async function setup(config: FullConfig) {
  const { mode, hash, playwrightCore } = runContext();
  if (hash)
    fs.writeFileSync(
      hash.output,
      JSON.stringify({
        hashes: hash.directory
          ? baselineHashes(hash.directory, true, !mode.startsWith('visual'))
          : {},
      }),
    );
  if (mode !== 'process') await checkBrowsers(config, playwrightCore);
}
