import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

import { screenshotMatching } from './matching.js';
import { serveDirectory } from './static-server.js';
import { validatePlaywrightVersions } from './versions.js';

test('serves a built shell and assets without exposing adjacent files or symlinks', async (t) => {
  const temp = await fs.mkdtemp(path.join(os.tmpdir(), 'shell-'));
  t.after(() => fs.rm(temp, { recursive: true, force: true }));
  const root = path.join(temp, 'dist');
  await fs.mkdir(root);
  await fs.writeFile(path.join(root, 'gallery.html'), '<main>Built shell</main>');
  await fs.writeFile(path.join(root, 'space %20.avif'), 'image');
  await fs.writeFile(path.join(root, 'icons.svg'), '<svg/>');
  await fs.writeFile(path.join(root, 'app.js'), 'export const ready = true');
  await fs.writeFile(path.join(temp, 'secret'), 'outside');
  await fs.symlink(path.join(temp, 'secret'), path.join(root, 'link'));
  const server = await serveDirectory(root, 'gallery.html');
  t.after(() => server.close());
  assert.equal(await (await fetch(server.url)).text(), '<main>Built shell</main>');
  const script = await fetch(new URL('app.js', server.url));
  assert.match(script.headers.get('content-type')!, /javascript/);
  assert.equal(await script.text(), 'export const ready = true');
  assert.equal(script.headers.get('cache-control'), 'no-store');
  assert.equal(script.headers.get('x-content-type-options'), 'nosniff');
  const svg = await fetch(new URL('icons.svg', server.url));
  assert.equal(svg.status, 200);
  assert.equal(svg.headers.get('content-type'), 'image/svg+xml');
  assert.equal(svg.headers.get('cache-control'), 'no-store');
  const image = await fetch(new URL('space%20%2520.avif?version=1', server.url));
  assert.equal(image.headers.get('content-type'), 'image/avif');
  assert.equal(await image.text(), 'image');
  for (const url of ['link', '%2e%2e%2fsecret', 'missing.ts', 'app.js.map'])
    assert.equal((await fetch(new URL(url, server.url))).status, 404, url);
  assert.equal((await fetch(server.url, { method: 'POST' })).status, 405);
  assert.equal(await (await fetch(server.url, { method: 'HEAD' })).text(), '');
  await assert.rejects(serveDirectory(root, '../secret'), /within the asset directory/);
});

test('serves immutable files with their MIME type or a binary fallback', async (t) => {
  const temp = await fs.mkdtemp(path.join(os.tmpdir(), 'mime-'));
  t.after(() => fs.rm(temp, { recursive: true, force: true }));
  await fs.writeFile(path.join(temp, 'index.html'), '<p>ok</p>');
  await fs.writeFile(path.join(temp, 'styles.css'), 'body{}');
  await fs.writeFile(path.join(temp, 'icon.PNG'), 'png');
  await fs.writeFile(path.join(temp, 'icons.svg'), '<svg/>');
  await fs.writeFile(path.join(temp, 'app.js'), 'export {}');
  await fs.writeFile(path.join(temp, 'data.json'), '{}');
  await fs.writeFile(path.join(temp, 'font.woff2'), 'w');
  await fs.writeFile(path.join(temp, 'blob.unknownext'), 'raw');
  await fs.writeFile(path.join(temp, 'proto.toString'), 'raw');
  const server = await serveDirectory(temp, 'index.html', false, { immutable: true });
  t.after(() => server.close());
  for (const [file, expected] of [
    ['index.html', 'text/html; charset=utf-8'],
    ['styles.css', 'text/css; charset=utf-8'],
    ['icon.PNG', 'image/png'],
    ['icons.svg', 'image/svg+xml'],
    ['app.js', 'text/javascript; charset=utf-8'],
    ['data.json', 'application/json'],
    ['font.woff2', 'font/woff2'],
    ['blob.unknownext', 'application/octet-stream'],
    ['proto.toString', 'application/octet-stream'],
  ] as const) {
    const res = await fetch(new URL(file, server.url));
    assert.equal(res.status, 200, file);
    assert.equal(res.headers.get('content-type'), expected, file);
    assert.equal(res.headers.get('cache-control'), 'private, max-age=31536000, immutable', file);
  }
});

test('host VRT serves Bazel sandbox links while rejecting URL traversal', async (t) => {
  const temp = await fs.mkdtemp(path.join(os.tmpdir(), 'host-shell-'));
  t.after(() => fs.rm(temp, { recursive: true, force: true }));
  const root = path.join(temp, 'dist');
  await fs.mkdir(root);
  await fs.writeFile(path.join(temp, 'built.html'), '<main>Host VRT</main>');
  await fs.symlink(path.join(temp, 'built.html'), path.join(root, 'index.html'));
  const server = await serveDirectory(root, 'index.html', true);
  t.after(() => server.close());
  assert.equal(await (await fetch(server.url)).text(), '<main>Host VRT</main>');
  assert.equal((await fetch(new URL('%2e%2e%2fbuilt.html', server.url))).status, 404);
  await assert.rejects(serveDirectory(root, '../built.html', true), /within the asset directory/);
});

test('SPA mode serves the entry point only for extensionless HTML navigations', async (t) => {
  const temp = await fs.mkdtemp(path.join(os.tmpdir(), 'spa-'));
  t.after(() => fs.rm(temp, { recursive: true, force: true }));
  const root = path.join(temp, 'dist');
  await fs.mkdir(path.join(root, 'assets'), { recursive: true });
  await fs.writeFile(path.join(root, 'index.html'), '<main>App</main>');
  await fs.writeFile(path.join(root, 'assets', 'app.js'), 'export {}');
  await fs.writeFile(path.join(temp, 'secret'), 'outside');
  await fs.symlink(path.join(temp, 'secret'), path.join(root, 'link'));
  const html = { headers: { accept: 'text/html,application/xhtml+xml' } };
  const plain = await serveDirectory(root);
  t.after(() => plain.close());
  assert.equal((await fetch(new URL('settings/profile', plain.url), html)).status, 404);
  const server = await serveDirectory(root, 'index.html', false, { spa: true, immutable: true });
  t.after(() => server.close());
  const direct = await fetch(new URL('index.html', server.url), html);
  assert.equal(direct.headers.get('cache-control'), 'private, max-age=31536000, immutable');
  assert.equal(await direct.text(), '<main>App</main>');
  for (const route of ['settings/profile?tab=1', 'assets']) {
    const fallback = await fetch(new URL(route, server.url), html);
    assert.equal(fallback.headers.get('cache-control'), 'no-store', route);
    assert.equal(await fallback.text(), '<main>App</main>', route);
  }
  assert.equal(await (await fetch(new URL('assets/app.js', server.url), html)).text(), 'export {}');
  for (const [route, init] of [
    ['settings/profile', {}],
    ['assets/missing.js', html],
    ['link', html],
    ['%2e%2e%2fsecret', html],
  ] as const)
    assert.equal((await fetch(new URL(route, server.url), init)).status, 404, route);
});

test('matching validates pixel budgets and preserves an explicit pixel-count budget', () => {
  assert.deepEqual(screenshotMatching({ maxDiffPixels: 5 }), {
    threshold: 0.1,
    maxDiffPixels: 5,
  });
  assert.deepEqual(screenshotMatching({ threshold: 0.2, maxDiffPixelRatio: 0.01 }), {
    threshold: 0.2,
    maxDiffPixelRatio: 0.01,
  });
  for (const value of [
    { maxDiffPixels: 0.5 },
    { threshold: 2 },
    { maxDiffPixelRatio: -1 },
    { threshold: NaN },
    { maxDiffPixels: 1, maxDiffPixelRatio: 0.1 },
  ])
    assert.throws(() => screenshotMatching(value));
});

test('requires stable Playwright >= 1.63 with matching test and core packages', () => {
  validatePlaywrightVersions('1.63.0', '1.63.0', '1.63.0');
  validatePlaywrightVersions('1.64.0', '1.64.0', '1.64.0');
  for (const version of ['1.62.9', '0.99.0', '1.63', '1.64.0-beta'])
    assert.throws(() => validatePlaywrightVersions(version, version, version), />= 1.63/);
  assert.throws(() => validatePlaywrightVersions('1.64.0', '1.63.0', '1.64.0'), /mismatch/);
  assert.throws(() => validatePlaywrightVersions('1.64.0', '1.64.0', '1.63.0'), /mismatch/);
  assert.equal(validatePlaywrightVersions(undefined, '1.65.1', '1.65.1'), '1.65.1');
  assert.throws(() => validatePlaywrightVersions(undefined, '1.65.1', '1.63.0'), /mismatch/);
  assert.throws(() => validatePlaywrightVersions(undefined, '1.62.9', '1.62.9'), />= 1.63/);
});
