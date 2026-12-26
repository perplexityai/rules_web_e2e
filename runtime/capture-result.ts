import fs from 'node:fs';
import path from 'node:path';

import { baselineDestination, validateBaselines, withBaselineUpdate } from './baselines.js';

/** Apply captured images to the source baselines they were compared with. */
export function applyCapture(
  directory: string,
  update: { workspace: string; baselineRelative: string; write: () => void },
) {
  const destination = baselineDestination(update.workspace, update.baselineRelative);
  const before = JSON.parse(
    fs.readFileSync(path.join(directory, 'artifacts/baseline-before.json'), 'utf8'),
  ) as { hashes: Record<string, string> };
  validateBaselines(path.join(directory, 'artifacts/reference'), true);
  validateBaselines(destination);
  withBaselineUpdate(destination, before.hashes, update.write);
}
