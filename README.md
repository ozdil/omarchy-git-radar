# Git Radar - Developer Commit and Multi-Repository Watchdog for Omarchy Linux

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![Git Radar Preview](preview.png)

Real-time multi-repository watchdog, dirty state detector, and developer pulse for Omarchy Linux (compatible with Omarchy 4.6 / Qt 6.12).

- **Version:** `1.4.0`
- **Author:** Ozan Özdil (ozdil)
- **License:** MIT
- **Plugin ID:** `ozdil.git-radar`

---

## Features

- **Developer Pulse:** Scans designated workspace directories (`~/Projects`, `~/src`, `~/Documents/antigravity`, `~/.gemini/antigravity/scratch`, `~/.config/omarchy/plugins`) up to 3 directory levels deep (capped at 20 repositories and a 2.5s monotonic deadline).
- **Horizontal & Vertical Bar Support:** Adapts cleanly to top/bottom bars (numeric dirty count badge) and left/right vertical bars (compact status dot using `root.barSize` and `root.vertical`).
- **Interactive Inspection Menus:** Expand repository entries to view branch status, commit hash, author, relative commit timestamp, upstream ahead/behind counts, and repository path.
- **File-Level Inspection:** Parses `git status --porcelain=v1 -z` to list modified, untracked, deleted, staged, renamed, and conflicted files (`[MOD]`, `[NEW]`, `[DEL]`, `[STG]`, `[REN]`, `[CNF]`).
- **Filter Navigation:** Switch between uncommitted repositories requiring attention and all tracked repositories, with loading, empty, and error states.
- **One-Click Launchers:** Open your preferred terminal emulator (`xdg-terminal-exec`, `foot`, `alacritty`, `kitty`) or file manager (`xdg-open --`) directly at the validated repository root.
- **Wayland Native Clipboard:** Pipes repository paths over `stdin` to `wl-copy` (fallback: `xclip -selection clipboard`) with exit-code-verified toast feedback.
- **Keyboard Navigation:** `j`/`k` (or arrow keys) to move, `Enter` to expand, `r` to refresh, `f` to toggle filter, `t` to open terminal, `o` to open files, `c` to copy path, `a` to toggle About, `Esc` to close.
- **Theme Integration:** Uses qualified `Commons.Color.*` tokens and `Style`/`Util` helpers in the shell panel (zero hardcoded surface/text colors), plus reactive luminance-aware light/dark theming and `"JetBrainsMono Nerd Font"` in the standalone QML dashboard.
- **Native Rust Engine:** Zero-panic release binary executing git subprocesses in isolated process groups with bounded memory caps and sanitized terminal/UI output.

---

## Dependencies

| Dependency | Required | Purpose |
| --- | --- | --- |
| `git` | Yes | Repository inspection (`status`, `branch`, `rev-list`, `log`) |
| `cargo` / `rustc` | Build | Compiling `gitradar-engine` from source |
| `wl-clipboard` | Optional | Native Wayland clipboard copy (`wl-copy`) |
| `xclip` | Optional | X11 clipboard fallback |
| `xdg-utils` | Optional | Opening repository paths with `xdg-open` |

---

## Installation and Setup

### Why Building from Source is Required
Precompiled binaries are not committed to Git so you can verify and compile the native engine locally.

### Step 1: Add the Plugin to Omarchy
```bash
omarchy plugin add https://github.com/ozdil/omarchy-git-radar.git
```

### Step 2: Build the Native Engine
Navigate to the plugin directory and compile the native binary:
```bash
cd ~/.config/omarchy/plugins/ozdil.git-radar
cargo build --release --locked
install -m 755 target/release/gitradar-engine ./gitradar-engine
```

### Step 3: Add to Omarchy Shell Configuration
Add `ozdil.git-radar` to `bar.layout.right` in `~/.config/omarchy/shell.json`:
```json
{
  "id": "ozdil.git-radar"
}
```

### Step 4: Restart Shell
```bash
omarchy-restart-shell
```

---

## CLI & Launcher Usage

The native scanner and launcher wrapper can be executed directly:

```bash
# Toggle the Omarchy shell panel (falls back to standalone Quickshell window)
./git-dashboard

# Force the standalone Quickshell window
./git-dashboard --standalone

# Run the CLI table directly
./git-dashboard --cli

# Direct native engine commands
gitradar-engine --scan
gitradar-engine --status
gitradar-engine --json
```

---

## Removal

1. Remove the `ozdil.git-radar` entry from `~/.config/omarchy/shell.json`.
2. Remove the plugin directory:
   ```bash
   omarchy plugin remove ozdil.git-radar
   ```
   (or remove `~/.config/omarchy/plugins/ozdil.git-radar`).
3. Reload the shell with `omarchy-restart-shell`.

---

## Security and Architecture Standards

- **Path & Repository Validation:** Rejects empty paths, leading `-` names/arguments, control and bidi override characters, symlinked `.git` entries, and external `gitdir:` targets outside the repository root.
- **Git Subprocess Isolation:** Runs `git` with `--no-optional-locks`, `GIT_OPTIONAL_LOCKS=0`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CEILING_DIRECTORIES`, `core.fsmonitor=false`, `core.hooksPath=/dev/null`, `diff.external=`, `diff.guiExternal=`, `core.pager=cat`, `protocol.allow=never`, and `--` delimiters inside isolated process groups with strict monotonic deadlines and bounded output buffers.
- **Clipboard & Terminal Safety:** Passes clipboard data exclusively through `stdin` (never command-line arguments) and strips ANSI CSI/OSC escape sequences, control characters, and Unicode bidi characters from displayed fields.
- **Launcher Hardening:** Wrapper scripts reject loader/build-control environment variables before re-executing under `/usr/bin/env -i`, preserve required XDG/Wayland/Hyprland/Qt/locale variables, compute NUL-delimited SHA-256 source provenance hashes, and atomically update non-symlink binaries and provenance stamps.
- **Plain Text UI:** Dynamic QML text elements use `textFormat: Text.PlainText` and validate external URLs against an `https://` allowlist pattern.

---

## Support & Sponsorship

If you find Git Radar useful and want to support independent Linux development:

<a href="https://buymeacoffee.com/ozdil" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 50px !important;width: 180px !important;" ></a>

---

## License

MIT License. See [LICENSE](LICENSE) for details.
