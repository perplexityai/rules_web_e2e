# Native component browser tests

Playwright **1.63.0** supplies `mount()` in `@playwright/test`.
Use `component_browser_test` with [preset browser](getting-started.md) for isolated Linux execution, or omit `browser` and [provision a host browser](host-browsers.md).
No experimental React package or second bundler needed.

```mermaid
flowchart LR
  Spec[Native Playwright spec] --> Mount["mount(storyId, props)"]
  Mount --> Gallery[Consumer gallery page]
  Gallery --> Shell[App providers and CSS]
  Shell --> Story[Component scenario]
  Story --> Assert[Interactions or screenshot comparison]
```

Consumer-owned gallery exposes `window.mount({story, props})` and `window.unmount()`, rendering into `#root`.
Its registry imports declared visual modules.
`.visual.tsx` declares `ComponentVisualModule` scenarios; `story` field part of Playwright's native mount protocol.
No Storybook integration involved.
Reuse React root for prop updates, reject unknown stories and render errors, and release root on unmount.
Put providers and callbacks in browser stories; pass serializable props from specs.
Runtime remains framework-free.

[typed React gallery](../examples/react/gallery.tsx) uses consumer-owned UI shell.
Build its HTML, JavaScript, CSS, and assets before testing and wrap output directory with `browser_shell`.
Runner serves it without bundler and selects compiled `*.browser.spec.js` files from `tests`.
Service workers blocked by default; optional compiled Playwright config can set `use.serviceWorkers` to `"allow"` when fixture needs one.

```ts
import { expect, test } from '@playwright/test';
import type { Counter } from './counter.visual';

test('retains state across prop updates', async ({ mount }) => {
  const component = await mount<typeof Counter>('Counter/Default', {
    title: 'First',
  });
  await component.getByRole('button', { name: 'Increment' }).click();
  await component.update({ title: 'Updated' });
  await expect(component.getByRole('status', { name: 'Count' })).toHaveText('1');
  await component.unmount();
  await expect(component).toBeEmpty();
});
```

VRT consumes **same visual modules and gallery** through `component_visual_test`.
Runtime generates screenshot tests from each enabled visual's `vrt` options and capture hooks.
No separate consumer screenshot specs.
Independent VRT targets must own separate baseline directories.

After [materializing the launcher](getting-started.md#run-the-example):

```sh
cd examples/react
.web-e2e/run test //:component_test //:component_visual_test
.web-e2e/run run //:component_visual_test.update
```

## Migrating experimental component tests

| Previous convention                              | Playwright 1.63 convention                             |
| ------------------------------------------------ | ------------------------------------------------------ |
| Imports from `@playwright/experimental-ct-react` | `@playwright/test`                                     |
| `mount(<Widget ... />)` in Node                  | Browser fixture plus `mount('Widget/Scenario', props)` |
| `component.update(<Widget ... />)`               | `component.update(props)`                              |
| Node callbacks and JSX children                  | Browser-owned scenario; assert DOM or network effects  |
| Mount hooks and provider wrappers                | Consumer gallery shell and fixture setup               |
| `ctViteConfig` and CT-managed server             | Built shell or compiled server adapter                 |
| `*.browser.spec.tsx` with inline JSX             | `*.browser.spec.tsx` and typed `*.visual.tsx`          |

Existing JSX-based specs require migration; this not compatibility shim.
Large repositories can adapt existing preview registry to gallery contract and retain their aliases, generated styles, auth fixtures, and CI reporters internally.
Keep both behavioral specs and VRT targets throughout migration.
Playwright/browser pins must match; minimum supported version 1.63.0.

## Bazel target

```starlark
load("@rules_web_e2e//component:defs.bzl", "browser_shell", "component_browser_test")

browser_shell(name = "gallery", assets = ":built_gallery", entry_point = "gallery.html")
component_browser_test(
    name = "component_test",
    browser = "@web_browser//:browser",
    tests = ":compiled_browser_specs",
    shell = ":gallery",
)
```

Source producer owns strict typechecking and transpilation; bundle producer owns providers, templates, and assets.
For existing app servers, same target also accepts `server`, `base_url`, or `base_url_env` instead of `shell`.
See [API reference](api.md).

Component targets share E2E selection, execution modes, and optional host `snapshot_dir`/`.update`.
They reject VRT `baselines`/`baseline_dir`; use a separate visual target for generated screenshots from shared modules.
