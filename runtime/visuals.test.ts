import assert from 'node:assert/strict';
import { test } from 'node:test';

import { visualCaptures, validateCaptures, type ComponentVisualModule } from './visuals.js';

const module: ComponentVisualModule = {
  id: 'components/CodeBlock',
  title: 'Code',
  visuals: [
    { visualId: 'longText', name: 'Long text', render: () => null },
    {
      visualId: 'interactive',
      name: 'Interaction only',
      render: () => null,
      vrt: false,
    },
    {
      visualId: 'dark',
      name: 'Dark',
      render: () => null,
      vrt: {
        screenshotName: 'code-dark',
        theme: 'dark',
        deviceScaleFactor: 2,
        hoverSelector: '#target',
        forcedColors: 'active',
      },
    },
  ],
};
test('visual modules enable capture by default and respect opt-outs and overrides', () => {
  const captures = visualCaptures([module]);
  assert.deepEqual(
    captures.map(({ id, screenshotName }) => ({ id, screenshotName })),
    [
      {
        id: 'components/CodeBlock/longText',
        screenshotName: 'code-block-long-text.png',
      },
      { id: 'components/CodeBlock/dark', screenshotName: 'code-dark.png' },
    ],
  );
  validateCaptures(captures);
  assert.equal(captures[1].hoverSelector, '#target');
  assert.equal(captures[1].forcedColors, 'active');
});
test('duplicate identities and unsafe screenshot destinations fail before capture', () => {
  assert.throws(() => visualCaptures([module, module]), /Duplicate/);
  assert.throws(
    () =>
      visualCaptures([
        {
          id: 'bad',
          title: 'Bad',
          visuals: [
            {
              visualId: 'forced',
              name: 'Forced',
              render: () => null,
              vrt: { forcedColors: 'on' as never },
            },
          ],
        },
      ]),
    /forced colors/,
  );
  const capture = visualCaptures([module])[0];
  for (const value of [
    [],
    [capture, capture],
    [{ ...capture, screenshotName: '../escape.png' }],
    [{ ...capture, deviceScaleFactor: 1.5 }],
    [{ ...capture, capture: 'fullPage' }],
    [{ ...capture, viewport: { width: 0, height: 100 } }],
    [{ ...capture, hoverSelector: '' }],
    [{ ...capture, forcedColors: 'on' }],
  ])
    assert.throws(() => validateCaptures(value));
});

test('capture modes survive gallery discovery and reject unsupported values', () => {
  for (const capture of ['element', 'viewport'] as const) {
    const captures = visualCaptures([
      {
        id: 'portal',
        title: 'Portal',
        visuals: [
          {
            visualId: 'dialog',
            name: 'Dialog',
            render: () => null,
            vrt: { capture },
          },
        ],
      },
    ]);
    validateCaptures(captures);
    assert.equal(captures[0].capture, capture);
  }
  assert.throws(
    () =>
      visualCaptures([
        {
          id: 'portal',
          title: 'Portal',
          visuals: [
            {
              visualId: 'dialog',
              name: 'Dialog',
              render: () => null,
              vrt: { capture: 'fullPage' as 'viewport' },
            },
          ],
        },
      ]),
    /Invalid visual capture mode/,
  );
});
