# Optional Linux runtime preset

`noble_20260901` file selection, not Ubuntu installation.
Its lock pins Ubuntu Noble archives from 2026-09-01 (glibc 2.39, for actiond's glibc 2.39 worker and Ubuntu 24.04+ hosts).
`jammy_20260901` (and `jammy_20260901_chromium` / `jammy_20260901_fonts`) pins Ubuntu 22.04 Jammy archives from 2026-09-01 where every bundled ELF requires `GLIBC <= 2.35`, so it runs on standard RBE workers with glibc 2.35+ (e.g. Ubuntu 22.04/24.04, Debian 12+) as well as `execution = "local"`.
Bazel downloads and verifies the `.deb` files, then extracts their inner `data.tar.*` payloads into one repository.
Selected links resolve inside that repository.
A declared coreutils action copies selected files into the runtime directory.
No TS unpack action runs for these presets.

Callers can replace preset through `linux_chromium_runtime(system=...)`.
Chromium and Node remain caller-owned inputs.

Manifest's `paths` selects ELF dependency closure for example's Chrome for Testing 153 headless shell (including its bundled graphics libraries), Node 24, and Bash/env/dirname/uname/readlink.
`noble_20260901_chromium` adds the libraries only Playwright's full Chromium `chrome-linux64` build loads (cairo, pango, CUPS and their dependencies); `linux_chromium_runtime(full_chromium = True)` selects it.
Its manifest `extends` `noble_20260901` and lists only the added packages and paths; the extension merges them and fails if it re-pins a shared package or remaps a shared path.
It stays a separate preset so headless-shell and font-only consumers do not fetch those packages; both x64 presets share package repositories, so common packages download once, and each consumer extracts only the runtime it uses.
`noble_20260901_electron` extends `noble_20260901_chromium` with the GTK 3 closure Electron links (gtk, gdk, gdk-pixbuf, epoxy, Wayland and Xcursor/Xinerama libraries); presets extend in a chain, base first, and each level gets the same pin and path checks.
`linux_system_launcher(executable, system)` runs such a binary on a `linux_system_runtime` of the preset, the same libraries and fontconfig `linux_chromium_runtime` builds on.
`noble_20260901_arm64` selects only the headless shell, Node and shell closure, since no arm64 consumer runs full Chromium yet.
NSS's dynamically loaded `libnssckbi`, `libsoftokn3`, `libfreebl3`, and `libfreeblpriv3` modules included explicitly.
Unrelated package-management tools, OS setup files, and Mesa/LLVM GPU drivers omitted.
This preset targets headless software rendering.

Font files and fontconfig policy retained as explicit rendering inputs.
`noble_20260901_fonts` holds only `etc/fonts` (the fontconfig directory) and `fonts`, from the same packages.
Set `FONTCONFIG_PATH` to an absolute path to its `etc/fonts`; fontconfig resolves `conf.d` under that path, so a relative one breaks.
They not inferred from ELF dependencies.
Adding custom fonts remains caller choice through `fonts`; changing system/font preset may require new screenshots.

`browserPackages` lists only packages supplying these selected files.
Bazel's native test-wrapper utilities built separately from source; see [internal test tools](../../internal/test_tools/README.md).

To update preset, inspect ELF `DT_NEEDED` entries recursively against pinned package contents, account for dynamically loaded modules, and update explicit file selection and package checksums.
Do not discover dependencies from host libraries during builds.
Validate both actiond integration suite and real consumer's screenshot comparisons; ELF inspection alone cannot establish browser compatibility.
