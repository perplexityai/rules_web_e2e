import path from 'node:path'
import {pathToFileURL} from 'node:url'
import {resolveRunfile} from %{resolver}

const bundle = resolveRunfile(%{bundle})
const {playwrightCli} = await import(pathToFileURL(path.join(bundle, 'runfiles.mjs')).href)
const args = process.argv.slice(2)
const serverOnly = process.platform === 'linux' && !process.env.DISPLAY && !process.env.WAYLAND_DISPLAY
if (serverOnly && !args.includes('--list') && !args.includes('--help') && !args.some(arg => /^--ui-(host|port)(=|$)/.test(arg)))
  args.push('--ui-host=127.0.0.1')
process.chdir(resolveRunfile(%{workspace}))
process.argv = [
  process.execPath, playwrightCli, 'test', '--config', path.join(bundle, 'playwright.config.mjs'),
  ...(!args.includes('--list') && !args.includes('--help') && !args.includes('--ui') ? ['--ui'] : []),
  ...args,
]
await import(pathToFileURL(playwrightCli).href)
