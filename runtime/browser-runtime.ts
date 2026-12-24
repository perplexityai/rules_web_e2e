import fs from 'node:fs';
import path from 'node:path';

export interface BrowserRuntime {
  root: string;
  executable: string;
  node: string;
  ffmpeg?: string;
  libraryDirs: string[];
  fontconfig: string;
  arch: 'x64' | 'arm64';
}

// actiond mounts its checksum-pinned glibc 2.39 at standard ELF paths. Prefer
// those libraries to any libc bundled with the browser, so loader and libc match.
export const workerLibraryPath = [
  '/lib/x86_64-linux-gnu',
  '/lib/aarch64-linux-gnu',
  '/lib64',
  '/lib',
  '/usr/lib/x86_64-linux-gnu',
  '/usr/lib/aarch64-linux-gnu',
  '/usr/lib',
].join(path.delimiter);

// Descriptor paths are validated at analysis time. Joining them lexically keeps
// every browser path under the one staged root, however the strategy staged it.
export function browserRuntime(inputs: string, runtime: BrowserRuntime) {
  if (process.platform !== 'linux' || process.arch !== runtime.arch)
    throw new Error(
      `Browser runtime requires Linux ${runtime.arch}; select a matching execution platform`,
    );
  const root = path.resolve(inputs, runtime.root);
  // The loader and fontconfig skip missing search directories, so a mis-staged
  // runtime would otherwise fall through to host libraries and fonts.
  const resolve = (field: string) => (relative: string) => {
    const file = path.join(root, relative);
    if (!fs.existsSync(file))
      throw new Error(`Browser runtime ${field} is missing from its declared root: ${relative}`);
    return file;
  };
  return {
    node: resolve('node')(runtime.node),
    env: {
      VRT_CHROMIUM_EXECUTABLE: resolve('executable')(runtime.executable),
      LD_LIBRARY_PATH: [
        workerLibraryPath,
        ...runtime.libraryDirs.map(resolve('library_dirs')),
      ].join(path.delimiter),
      FONTCONFIG_PATH: resolve('fontconfig')(runtime.fontconfig),
    },
  };
}
