# Development and releases

Install [Bazelisk](https://github.com/bazelbuild/bazelisk), Node.js 24+, and pnpm version pinned in `package.json` (Corepack can select it automatically).

```sh
pnpm install --frozen-lockfile
pnpm hooks:install
pnpm build
pnpm test
pnpm test:bcr
```

Corresponding Bazel commands `bazelisk build //...` and `bazelisk test //...`.
Run `bazelisk test //...` inside [`bcr_test/`](../bcr_test/) to test module as dependency.
[BuildBuddy Workflows](../buildbuddy.yaml) runs Bazel 9.2.0/8.6.0 module/BCR and host-browser checks on Linux.
[GitHub Actions CI](../.github/workflows/ci.yaml) runs them on macOS, plus worker artifact smoke on macOS/Windows.
[Local Linux browsers](../.github/workflows/local-linux.yaml) run namespace checks, and [KVM VRT](../.github/workflows/actiond-production.yaml) runs production VRT.
Local overrides belong in `.bazelrc.user`.

Lefthook validates Conventional Commit messages, for example `feat: add browser test rule` or `fix: resolve test runfiles`.
CI also validates pull request titles and commits.
Use conventional title for squash merges so Release Please can determine next version.

## Release automation

Release Please maintains PR updating `version.txt`, `CHANGELOG.md`, and `.release-please-manifest.json`.
Merging it creates version tag.
Module release workflow builds attested archive, publishes it to GitHub Releases, and submits BCR update.
See [workflow](../.github/workflows/module_release.yaml) and [BCR configuration](../.bcr/config.yml) for publishing destinations.

`MODULE.bazel` uses development version `0.0.0`; Release Please tracks the release in `version.txt`.
Archive `rules_web_e2e-vX.Y.Z.tar.gz` has prefix `rules_web_e2e-X.Y.Z`.
The [module release workflow](../.github/workflows/module_release.yaml) tests the tag, packages the attested archive, and submits the BCR update.

Maintainers configure these Actions secrets with access to this repository:

- `GH_RELEASE_TOKEN`: PAT with repository access and Contents, Pull requests, and Issues write permissions.
  PAT lets generated tags trigger downstream workflows.
- `BCR_PUBLISH_TOKEN`: token for configured registry fork and [publish-to-bcr integration](https://github.com/bazel-contrib/publish-to-bcr#a-note-on-release-automation).

Prepare archive locally for existing tag:

```sh
.github/workflows/release_prep.sh v0.1.0 > release_notes.txt
```

`module-release` workflow accepts existing tag through manual dispatch for retries.
Running local preparation script does not publish release.

### Launcher releases

Consumers download the launcher pinned in [`launcher/versions.bzl`](../launcher/versions.bzl), so launcher changes reach them only after a new launcher release:

1. Merge the change in `launcher/src`.
2. Tag that commit on `main` as `launcher-vX.Y.Z` once its CI has passed.
   The [launcher release workflow](../.github/workflows/launcher-release.yml) builds, checks and publishes the binaries.
3. Set `VERSION` and `SHA256` in `launcher/versions.bzl` from the release's `SHA256SUMS`.

Each `vX.Y.Z` module release also carries the binaries and `SHA256SUMS` of the launcher release it pins.

When the rules and the launcher must change together, for example in the job file format, do not release the module between steps 1 and 3.
