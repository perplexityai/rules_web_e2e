#!/usr/bin/env bash
# Downloads the launcher release pinned in launcher/versions.bzl and checks it against the pinned checksums.
#
# Usage: download_launchers.sh <new directory>
set -euo pipefail

directory=$1
versions=launcher/versions.bzl
version=$(sed -n 's/^VERSION = "\(.*\)"$/\1/p' "$versions")
mkdir "$directory"
gh release download "launcher-v$version" --dir "$directory" --pattern 'launcher_*' --pattern SHA256SUMS

pinned=$(sed -n 's/^    "\([a-z0-9_]*\)": "\([0-9a-f]\{64\}\)",$/\2  launcher_\1/p' "$versions")
# Also fails if either side has a platform that the other lacks.
diff <(sort <<< "$pinned") <(sort "$directory/SHA256SUMS")
(cd "$directory" && sha256sum --check --strict SHA256SUMS)
