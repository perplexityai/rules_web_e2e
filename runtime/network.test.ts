import assert from 'node:assert/strict';
import { test } from 'node:test';

import { remoteAppUrl } from './network.js';

test('remote application URLs keep their path and reject ambiguous destinations', () => {
  const url = 'https://app.example/nested/?locale=fr';
  assert.equal(remoteAppUrl(url), url);
  for (const value of [
    '',
    '/relative',
    'file:///tmp/index.html',
    'https://' + 'user:secret' + '@app.example',
    'https://*.example',
    'https://app.example/#fragment',
  ])
    assert.throws(() => remoteAppUrl(value));
});
