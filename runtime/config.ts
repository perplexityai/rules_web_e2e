import path from 'node:path';

import type { PlaywrightTestConfig } from '@playwright/test';

import { runContext } from './run-context.js';

export interface BrowserConfigOptions {
  root: string;
  viewport?: { width: number; height: number };
}

export interface ComponentBrowserConfigOptions extends BrowserConfigOptions {
  /** Gallery path relative to the application URL, or a URL on the same origin. */
  gallery: string;
}

export interface VisualConfigOptions extends BrowserConfigOptions {
  tolerance?: number;
}

// Headless shell defaults to full hinting, which autohints unhinted fonts and
// snaps glyph advances to whole pixels. Desktop Chrome on Linux uses slight
// hinting and Mac/Windows don't snap, so match what users see.
export function declaredBrowser() {
  const { chromium, chromiumSandbox } = runContext();
  return {
    executablePath: chromium!,
    chromiumSandbox,
    // The zygote needs the sandbox's namespaces.
    args: ['--font-render-hinting=none', ...(chromiumSandbox ? [] : ['--no-zygote'])],
  };
}

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}; run the VRT target through Bazel`);
  return value;
}

export function processConfig({ root }: BrowserConfigOptions): PlaywrightTestConfig {
  return {
    testDir: root,
    testMatch: '**/*.spec.ts',
    testIgnore: ['**/*.visual.spec.ts', '**/*.browser.spec.{ts,tsx}'],
    forbidOnly: true,
    retries: 0,
    workers: 1,
    timeout: 30_000,
    updateSnapshots: 'none',
    outputDir: path.join(required('VRT_OUTPUTS'), 'artifacts'),
    reporter: [
      ['list'],
      [
        'junit',
        {
          outputFile:
            process.env.XML_OUTPUT_FILE || path.join(required('VRT_OUTPUTS'), 'junit.xml'),
        },
      ],
    ],
  };
}

export function e2eConfig({
  root,
  viewport = { width: 1280, height: 720 },
}: BrowserConfigOptions): PlaywrightTestConfig {
  return {
    ...processConfig({ root }),
    use: {
      baseURL: required('VRT_APP_URL'),
      browserName: 'chromium',
      headless: true,
      viewport,
      contextOptions: { reducedMotion: 'reduce' },
      locale: 'en-US',
      timezoneId: 'UTC',
      colorScheme: 'light',
      trace: 'retain-on-failure',
      screenshot: 'only-on-failure',
    },
  };
}

/** Screenshot-specific policy on top of the common browser execution settings. */
export function visualConfig({
  root,
  viewport,
  tolerance = 0,
}: VisualConfigOptions): PlaywrightTestConfig {
  if (!Number.isFinite(tolerance) || tolerance < 0 || tolerance > 1)
    throw new Error('tolerance must be a pixel mismatch ratio between 0 and 1');
  const { baselines, update } = runContext();
  const defaults = e2eConfig({ root, viewport });
  return {
    ...defaults,
    // Bazel shards split tests, not files, so one gallery spec spreads across them.
    fullyParallel: true,
    use: { ...defaults.use, launchOptions: declaredBrowser() },
    testMatch: '**/.rules-visual.spec.ts',
    testIgnore: [],
    updateSnapshots: update ? 'all' : 'none',
    snapshotPathTemplate: path.join(baselines!, '{arg}{ext}'),
    expect: {
      toHaveScreenshot: {
        animations: 'disabled',
        caret: 'hide',
        scale: 'css',
        threshold: 0.1,
        maxDiffPixelRatio: tolerance,
      },
    },
  };
}

/** Native mount fixtures with consumer-owned gallery rendering and providers. */
export function componentBrowserConfig({
  gallery,
  ...options
}: ComponentBrowserConfigOptions): PlaywrightTestConfig {
  const defaults = e2eConfig(options);
  const base = new URL(defaults.use!.baseURL!);
  if (!gallery.trim()) throw new Error('Component gallery must not be empty');
  const url = new URL(gallery, base);
  if (url.origin !== base.origin || url.username || url.password || url.hash)
    throw new Error(
      'Component gallery must stay on the application origin without credentials or fragments',
    );
  return {
    ...defaults,
    testMatch: '**/*.browser.spec.{ts,tsx}',
    testIgnore: '**/*.visual.spec.ts',
    use: {
      ...defaults.use,
      baseURL: url.href,
      serviceWorkers: 'block',
    },
  };
}

export type { VisualMatching } from './matching.js';
