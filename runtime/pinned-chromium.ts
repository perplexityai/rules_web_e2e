import fs from 'node:fs';
import path from 'node:path';

export interface PinnedChromiumOptions {
  label: string;
  root: string;
  executable: string;
  loader: string;
  libraryDirs: string[];
  directory: string;
}

const quote = (value: string) => `'${value.replaceAll("'", `'\\''`)}'`;

function elfMachine(file: string): number | undefined {
  const header = Buffer.alloc(20);
  const fd = fs.openSync(file, 'r');
  try {
    if (fs.readSync(fd, header, 0, header.length, 0) < header.length) return undefined;
  } finally {
    fs.closeSync(fd);
  }
  if (header.readUInt32BE(0) !== 0x7f454c46) return undefined;
  return header[5] === 2 ? header.readUInt16BE(18) : header.readUInt16LE(18);
}

function loaderProblem(loader: string, executable: string) {
  if (!fs.existsSync(loader)) return 'does not exist in the runtime root';
  if (!fs.statSync(loader).isFile()) return 'is not a file';
  const machine = elfMachine(loader);
  if (machine === undefined) return 'is not an ELF file';
  if (machine !== elfMachine(executable))
    return `targets a different architecture than ${path.basename(executable)}`;
  return undefined;
}

/**
 * Returns a Chromium launcher that runs the browser and every process it execs
 * under the runtime's own loader and libraries.
 *
 * The host's ELF interpreter cannot load the runtime's libc, so the runtime
 * loader must start each process. Invoked that way, /proc/self/exe names the
 * loader, which has two consequences. Chromium looks for its resources beside
 * /proc/self/exe, so the loader is copied into a directory that links every
 * bundle file (a link would resolve back to the loader's own directory).
 * Children re-exec /proc/self/exe, so the browser is told to start them through
 * this launcher instead: --browser-subprocess-path covers renderer, GPU and
 * utility processes, and --zygote-cmd-prefix covers the zygote, which ignores it.
 */
export function pinnedChromium(options: PinnedChromiumOptions): string {
  const { executable, directory } = options;
  const loader = path.join(options.root, options.loader);
  const problem = loaderProblem(loader, executable);
  if (problem)
    throw new Error(
      `browser_runtime ${options.label}: loader "${options.loader}" ${problem}; ` +
        'set its loader attribute to the glibc dynamic loader shipped in root for its arch',
    );
  // The scripts sit outside the linked bundle so no bundle entry can collide with them.
  const linked = path.join(directory, 'bundle');
  fs.mkdirSync(directory);
  fs.mkdirSync(linked);
  const bundle = path.dirname(executable);
  const pinnedLoader = path.join(linked, path.basename(loader));
  for (const entry of fs.readdirSync(bundle))
    if (entry !== path.basename(loader))
      fs.symlinkSync(path.join(bundle, entry), path.join(linked, entry));
  fs.copyFileSync(loader, pinnedLoader, fs.constants.COPYFILE_EXCL);
  fs.chmodSync(pinnedLoader, 0o555);
  const launcher = path.join(directory, 'launch-chromium');
  const zygote = path.join(directory, 'launch-zygote');
  const command = [
    pinnedLoader,
    '--library-path',
    options.libraryDirs.map((dir) => path.join(options.root, dir)).join(path.delimiter),
    path.join(linked, path.basename(executable)),
    `--browser-subprocess-path=${launcher}`,
    `--zygote-cmd-prefix=${zygote}`,
  ];
  fs.writeFileSync(launcher, `#!/bin/bash\nexec ${command.map(quote).join(' ')} "$@"\n`, {
    mode: 0o555,
    flag: 'wx',
  });
  // A command prefix receives the program Chromium would have run, here the loader.
  fs.writeFileSync(zygote, `#!/bin/bash\nshift\nexec ${quote(launcher)} "$@"\n`, {
    mode: 0o555,
    flag: 'wx',
  });
  return launcher;
}
