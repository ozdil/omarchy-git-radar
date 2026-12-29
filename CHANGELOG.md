# Changelog

All notable changes to this project will be documented in this file.

## [1.4.0] - 2026-12-29

### Compatibility & UI
- **Omarchy 4.6 / Qt 6.12 compatibility (`Panel.qml`):** Added `import qs.Commons as Commons` and qualified all `Color.*` references as `Commons.Color.*`.
- **Standardized theme tokens:** Added `vertical`, `barSize`, `foreground`, `accent`, `urgent`, `warning`, `successColor`, `textSecondary`, `textTertiary`, `subtleFill`, `hoverFill`, `selectedFill`, and `fontFamily`, removing hardcoded surface/text/status colors and switching inactive icon tinting to `Qt.darker(root.barForeground, 1.55)`.
- **Vertical bar support:** Adapted `Panel.qml` sizing via `root.vertical` and `root.barSize`, hiding the numeric count badge on vertical bars in favor of a compact status dot.
- **Layout, states, and modal polish:** Switched to a `ColumnLayout` with pinned header/footer and scrollable `Flickable` list, added loading/error/empty states, fixed text elision/clipping and `toastNotification`/`branchRow` sizing bindings, kept keyboard selection scrolled into view, standardized English About modal labels with scrollable layout and `background: "#FFDD00"` styling, and fixed manifest fallback path to use `XDG_CONFIG_HOME` / `HOME` without hardcoded user paths.
- **Standalone QML fixes (`qml/`):** Fixed `Theme.qml` string-channel color conversion via `Qt.color(...)`, added luminance-based light-theme detection when `mode` is omitted, standardized on `"JetBrainsMono Nerd Font"`, resolved `omarchyStateDir` via `XDG_STATE_HOME`, fixed unquoted TOML hex parsing, removed unused `Quickshell.Io` import in `shell.qml`, and hardened `MainWindow.qml` with `Text.PlainText`, error/loading states, exit-code-aware actions, and watchdogs.

### Security
- **Hardened Rust engine (`src/main.rs`):** Validated repository and action paths (rejecting leading `-`, control/bidi characters, symlinked `.git` entries, and external `gitdir:` targets), isolated git subprocesses with `--no-optional-locks`, `GIT_OPTIONAL_LOCKS=0`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CEILING_DIRECTORIES`, `core.fsmonitor=false`, `core.hooksPath=/dev/null`, `core.pager=cat`, `protocol.allow=never`, and `--` delimiters, ran git via `current_dir` instead of `-C`, upgraded status parsing to `--porcelain=v1 -z` and log parsing to `%x00` delimiters, stripped ANSI CSI/OSC and Unicode bidi sequences in `sanitize()`, detached stdio on launched terminal/file-manager apps, verified `wl-copy`/`xclip` exit status over `stdin`, eliminated non-test `.unwrap()` calls, and raised path/branch/name limits so action paths are not truncated.
- **Hardened launcher scripts (`git-dashboard`, `git-scanner`, `git-status`):** Rejected prohibited build/loader variables before `env -i`, preserved required Omarchy/XDG/Wayland/Hyprland/Qt/locale variables in `git-dashboard`, fixed the unbound `DIR` bug in `git-dashboard`, tried `omarchy-shell ozdil.git-radar toggle` before `quickshell ipc call` (unless `--standalone` or `--cli` is passed), switched provenance hashing to NUL-delimited `find -print0 | sort -z | xargs -0`, added non-symlink and 64-hex digest checks, and performed atomic binary/stamp replacement.
- **Metadata hygiene:** Removed self-declared `"verified": true` from `manifest.json` (and verification badge from READMEs), set `activation: "on-demand"`, completed `barWidget` metadata, synced `Cargo.toml`/`Cargo.lock`/`PKGBUILD`/`Panel.qml` to `1.4.0`, and expanded `PKGBUILD` to install `qml/`, `gitradar.desktop`, and `CHANGELOG.md`.

### Testing & CI
- Added Rust unit tests covering repo/action path validation, symlink/external `.git` rejection, ANSI/OSC/bidi sanitization, porcelain `-z` parsing, `rev-list` and NUL-delimited `log` parsing (including pipes in commit subjects), and full `inspect_repo` + JSON roundtrip.
- Added `.github/workflows/ci.yml` running `cargo clippy --all-targets -- -D warnings`, `cargo test --locked`, and `shellcheck`.

## [1.3.1] - Previous Release
- Standardized dynamic manifest About modal and marketplace metadata.
- Added `SECURITY.md`, CodeQL workflow, issue/PR templates, and `FUNDING.yml`.
