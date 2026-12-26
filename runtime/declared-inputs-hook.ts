// Loaded with --import into Playwright processes so test and config modules
// can only resolve outputs the test declares.
import childProcess from 'node:child_process';
import fs from 'node:fs';
import module, { syncBuiltinESMExports } from 'node:module';
import { fileURLToPath } from 'node:url';

import { undeclaredInput, undeclaredInputError } from './declared-inputs.js';

const inputs = process.env.VRT_INPUTS;
const workspace = process.env.TEST_WORKSPACE;
const hooks = (module as unknown as { registerHooks?: (hooks: object) => void }).registerHooks;
if (inputs && workspace) {
  // Without the hook, undeclared outputs in the execroot would resolve silently.
  if (!hooks)
    throw new Error(
      `Node ${process.version} lacks module.registerHooks, so this test cannot enforce declared inputs. ` +
        'Use Node 22.15+ on 22.x, or 23.5+.',
    );
  hooks({
    resolve(
      specifier: string,
      context: { parentURL?: string },
      nextResolve: (specifier: string, context: object) => { url: string },
    ) {
      const resolved = nextResolve(specifier, context);
      if (resolved.url.startsWith('file:')) {
        const file = fileURLToPath(resolved.url);
        const runfile = undeclaredInput(file, inputs, workspace);
        if (runfile) throw undeclaredInputError(specifier, context.parentURL, file, runfile);
      }
      return resolved;
    },
  });
}

// Some workers supply /bin/bash but not /bin/sh. Adapt only Node's implicit
// shell, which Playwright uses for webServer commands.
if (!fs.existsSync('/bin/sh') && fs.existsSync('/bin/bash')) {
  const spawn = childProcess.spawn;
  childProcess.spawn = ((
    command: string,
    args: string[] | childProcess.SpawnOptions,
    options?: childProcess.SpawnOptions,
  ) => {
    if (!Array.isArray(args)) {
      options = options ?? args;
      args = [];
    }
    if (options?.shell === true) options = { ...options, shell: '/bin/bash' };
    return spawn(command, args, options ?? {});
  }) as typeof spawn;
  syncBuiltinESMExports();
}
