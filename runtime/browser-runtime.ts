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

function insideRoot(root: string, file: string) {
  return root !== path.sep && file.startsWith(root + path.sep);
}

function isValidRelativePath(relative: string) {
  return Boolean(
    relative &&
    !path.isAbsolute(relative) &&
    !relative.split('/').some((p) => !p || p === '.' || p === '..'),
  );
}

function sandboxBackingRoot(root: string, relative: string, target: string, file: string) {
  const link = fs.lstatSync(target).isSymbolicLink()
    ? path.resolve(path.dirname(target), fs.readlinkSync(target))
    : file;
  const suffix = path.sep + relative;
  if (!link.endsWith(suffix)) return undefined;
  const candidate = link.slice(0, -suffix.length);
  if (!candidate) return undefined;
  const backing = fs.realpathSync(candidate);
  if (backing === root || !insideRoot(backing, file)) return undefined;
  return backing;
}

/** Resolve only declared runtime files; never fall back to a host browser. */
export function browserRuntime(inputs: string, runtime: BrowserRuntime, host = false) {
  if (process.platform !== 'linux' || process.arch !== runtime.arch)
    throw new Error(
      `Browser runtime requires Linux ${runtime.arch}; select a matching execution platform`,
    );
  const root = fs.realpathSync(path.join(inputs, runtime.root));
  const declaredPaths = [
    runtime.node,
    runtime.executable,
    ...runtime.libraryDirs,
    runtime.fontconfig,
  ];
  for (const relative of declaredPaths) {
    if (!isValidRelativePath(relative))
      throw new Error(`Invalid browser runtime path: ${relative}`);
  }
  let backingRoot: string | undefined;
  const verifyBackingRoot = (backing: string) => {
    if (backingRoot !== undefined) return backingRoot === backing;
    // Bazel's linux-sandbox materializes a declared directory as a real sandbox
    // directory of per-file symlinks into one execroot tree. Accept that backing
    // root only when every present declared entry also resolves inside it.
    for (const entry of declaredPaths) {
      if (!fs.existsSync(path.join(root, entry))) continue;
      let resolved: string;
      try {
        resolved = fs.realpathSync(path.join(backing, entry));
      } catch {
        return false;
      }
      if (!insideRoot(backing, resolved)) return false;
    }
    backingRoot = backing;
    return true;
  };
  const resolve = (relative: string) => {
    const target = path.join(root, relative);
    const file = fs.realpathSync(target);
    if (!host && !insideRoot(root, file)) {
      const backing = sandboxBackingRoot(root, relative, target, file);
      if (!backing || !verifyBackingRoot(backing))
        throw new Error(`Browser runtime path escapes declared root: ${relative}`);
    }
    return file;
  };
  return {
    node: resolve(runtime.node),
    env: {
      VRT_CHROMIUM_EXECUTABLE: resolve(runtime.executable),
      LD_LIBRARY_PATH: [workerLibraryPath, ...runtime.libraryDirs.map(resolve)].join(
        path.delimiter,
      ),
      FONTCONFIG_PATH: resolve(runtime.fontconfig),
    },
  };
}
