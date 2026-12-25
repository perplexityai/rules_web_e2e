import { runfiles } from '@bazel/runfiles';

// to_rlocation_path already supplies canonical repository names.
export function resolveRunfile(rlocation) {
  return runfiles.resolve(rlocation, '');
}
