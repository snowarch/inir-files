# iNiR Files

The native file manager of the **iNiR** desktop ecosystem. Built in QML on **qs-rs** (the iNiR runtime) over a multi-core Rust engine (`inir-files-core`).

![iNiR Files dark workspace with live Markdown preview](docs/shots/workspace-dark.webp)

<details>
<summary>Light mode & built-in Disk Space Analyzer</summary>

![iNiR Files light workspace with syntax-highlighted Rust preview](docs/shots/workspace-light.webp)
![Multi-core disk space analyzer](docs/shots/disk-space.webp)

</details>

---

## Who it is for

- **iNiR users on Niri and Umbriel** who want a file manager that matches their desktop's palette, fonts, corners and motion without dragging in GTK or KDE theming mismatches.
- **Tiling-WM & keyboard-first users** who split, open/detach tabs into tiled windows in one click, jump with a command palette (`Ctrl+K`), and filter folders in memory (`Ctrl+/`).
- **Everyday LAN & system workflows** with built-in **LocalSend v2.1** nearby file sharing (auto-discovery, send & receive), **Open as Administrator** mode via Polkit (`pkexec`, GUI never runs as root), and a native XDG Desktop Portal file picker.
- **Media & code folders** that need fast thumbnails, a full-bleed photo gallery (`Ctrl+4`), Miller columns (`Ctrl+3`), rich previews (Markdown, code, PDF, video, audio, EXIF/HDR metadata) and an instant disk-space lens (`Ctrl+Shift+U`).

- **File conversion:** Right-click a supported file and choose **Convert to…**. Images use ImageMagick (`magick`), audio and video use FFmpeg, and office documents use LibreOffice when installed. Outputs keep the correct extension and never overwrite another file. Optionally move the original to the trash after a successful conversion. AppImages ask before running or granting execute permission.

## Language

Files follows the UI language selected in iNiR Settings when one is explicitly selected. In Automatic mode, or outside iNiR, it follows the session's message locale and language preferences (LC_ALL, LC_MESSAGES, LANG and LANGUAGE). Spanish locales use the Latin American Spanish catalogue; English is the source and fallback for languages without a catalogue. Date and number formats follow the system locale.

## Relation to iNiR

iNiR Files is a companion app of [iNiR](https://inir.space), not a hard-coupled shell panel:

- **Live visual sync:** Watches iNiR's generated `app-palette.json`, `app-look.json` and `theme-meta.json` (and falls back cleanly to neutral graphite + blue accent when run without iNiR). Scheme, wallpaper tint strength, font family, title/mono fonts, scale and corner rounding update live with zero restart.
- **Wallpaper integration:** Sets any image or video directly as the desktop wallpaper over iNiR's IPC.
- **Shared runtime:** Runs exclusively on `qs-rs`, the iNiR QML runtime, serves `org.freedesktop.FileManager1` on D-Bus for "Show in folder", and ships a native `org.freedesktop.impl.portal.FileChooser` backend (toggleable in Settings with automatic backup and restore of your previous picker) for Open/Save dialogs in Discord, Firefox, Chrome and Electron apps.

## Aesthetic & design principles

- **Tonal hierarchy, not bordered card soup:** Three calm planes (`rail` → `canvas` → `aside`), elevated sheets/menus (`raised`) with a 1 px top light edge, and restrained whitespace instead of outlines around every control.
- **Crisp interaction:** Solid hover/press surface tokens (`cardHover` / `cardPress`) with 65 ms transitions so fast pointer sweeps never flicker or leave trailing smears.
- **Adapts to tiling layouts:** Narrow half-screen Niri/Umbriel tiles collapse the 4-view pill into a 1-click view switcher (never burying view switching), clamp the preview pane automatically, and let you drag-resize the left sidebar, preview aside, split divider and Miller columns (double-click any seam to reset).
- **Calm, customizable Start page:** Wallpaper fades softly into the canvas; shows only real system utility (system folders, storage bars, recent files hidden when empty) and lets you toggle any section live from the top-right customize menu.

## How it works

```
┌──────────────────────────────────────────────────────────┐
│  QML UI on qs-rs (single process, multi-window, IPC)     │
│  ├─ Per-key reactive Prefs & per-pane live zoom/filter   │
│  ├─ LRU Back/Forward cache & lazy split/background tabs  │
│  ├─ Bucket-aligned GPU thumbnails (128/256/512/1024 px)  │
│  └─ Views: Start, Grid, List, Columns, Gallery, Split    │
└───────────────────────────┬──────────────────────────────┘
                            │ line-delimited JSONL (stdin/stdout)
┌───────────────────────────▼──────────────────────────────┐
│  inir-files-core (Rust, multi-core worker pools)         │
│  ├─ Listing, inotify watch, freedesktop thumbnails       │
│  ├─ Parallel fuzzy search + ripgrep content search       │
│  ├─ Parallel same-fs disk space analyzer (space_map)     │
│  ├─ Jobs (copy/move/trash/archives) + conflict prompts   │
│  ├─ Native LocalSend v2.1 (UDP multicast + HTTPS/HTTP)   │
│  ├─ Polkit Administrator helper (pkexec --admin-helper)  │
│  ├─ GVfs remote mounts (sftp, smb, ftp, webdav, nfs)     │
│  └─ D-Bus FileManager1 & XDG Portal FileChooser backend  │
└──────────────────────────────────────────────────────────┘
```

One `qs` process hosts every open window; launching `inir-files PATH` hands paths to the running instance over IPC. All disk I/O, recursive walks, thumbnail generation, media probing, Markdown rendering, LocalSend transfers and file jobs run off the UI thread in Rust. Elevated operations run inside an isolated Polkit helper over a private pipe so the Wayland GUI never runs as root.

## Speed & comparison

Measured locally on Linux (x86_64):

| Workload | Result |
|---|---|
| Thumbnails (1,000 JPEG + 200 PNG + 30 MP4) | **258 / s**; first 60 ready in **164 ms** (**12–20 ms** with EXIF thumb) |
| Parallel fuzzy name search (`hpq` → `HomePane.qml`) | **6 ms** across 1,230 entries (multi-core work-stealing) |
| Parallel disk space scan (`space_map`, 534 MB / 35 subtrees) | **291 ms** streamed live |
| Miller columns reuse (24 navigation steps) | **507** delegates created (down from 1,831); cached revisit instant |
| In-folder fuzzy filter (`Ctrl+/`) & Command Palette (`Ctrl+K`) | **< 1 ms** (in-memory, zero disk I/O) |
| Back / Forward folder revisits | **Instant** (LRU listing cache + silent disk revalidation) |
| Memory management | Uncached unique thumbnails, lazy split pane, inactive tab view unload after 5 s, glibc arena trim |

### Honest comparison

| Capability | iNiR Files | Dolphin | Nautilus | Thunar |
|---|---|---|---|---|
| Live iNiR palette / fonts / rounding sync | Native | Manual theme | Manual theme | Manual theme |
| Native LocalSend v2.1 (discover, send, receive) | Built-in | No | No | No |
| Open as Administrator (Polkit, non-root GUI) | Built-in (`admin://`) | Via `kio-admin` | Via `admin://` GVfs | No (root GUI) |
| Native XDG Desktop Portal FileChooser | Built-in | Via `xdg-desktop-portal-kde` | Via `xdg-desktop-portal-gtk` | No |
| Tiling-WM tab tear-off & split-pane detach | Built-in | Partial | Partial | No |
| Command & Jump Palette (`Ctrl+K`) | Built-in | No | No | No |
| Built-in multi-core Disk Space Analyzer | Built-in | Via Filelight | Via Baobab | No |
| Miller Columns + Full-bleed Gallery (`Ctrl+3`/`4`) | Built-in | No | No | No |
| Quick Look (`Space`: PDF, MD, code, media, fonts) | Built-in | Limited | Via Sushi | No |
| Per-folder view memory | Built-in | Built-in | No | No |
| Startup RAM footprint | ~200–310 MB (Qt/QML) | ~90–140 MB | ~70–110 MB | ~35–55 MB |
| Plugin / third-party extension ecosystem | Minimal by design | Extensive | Extensions | Plugins |

## Highlights & shortcuts

### Built-in LocalSend v2.1
- **Auto-discovery on LAN:** Listens on UDP multicast `224.0.0.167:53317` with `SO_REUSEADDR`/`SO_REUSEPORT` (coexists cleanly with a standalone LocalSend app), plus a fast `/24` subnet scan and manual IP fallback.
- **Send from anywhere:** Right-click any files or folders → **Send via LocalSend**, drag and drop onto **LocalSend** in the sidebar, or open the **LocalSend** sheet (`Ctrl+K` → `LocalSend`). Supports PIN-protected receivers and preserves folder trees.
- **Receive safely:** Dual HTTPS/HTTP server (pure Rust `rustls` + self-signed SHA-256 cert) streams incoming files to disk with a live accept/decline dialog (or optional **Auto-accept** in Settings).

### Open as Administrator
- **Zero root GUI:** Authenticates once through your desktop Polkit agent (`pkexec`), runs a strictly scoped elevated file helper over a private pipe, and exits automatically on **Exit** or after 15 minutes idle.
- **Everywhere you need it:** Appears on permission-denied folders (such as `/root`), folder context menus, the `...` menu, Command Palette, and `admin:///path` in the path bar, with an amber warning banner while active.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `Ctrl+K` / `Ctrl+P` | Command & Jump Palette (`Enter` open, `Ctrl+Enter` new tab, `Alt+Enter` new tiled window) |
| `Ctrl+/` | Instant in-folder fuzzy filter (zero disk I/O) |
| `Ctrl+F` | Search by name, wildcard or file contents (`ripgrep`); choose folder, subfolders, Home or indexed locations; filter by type, modified date and size; order results |
| `Ctrl+Shift+U` | Multi-core Disk Space Analyzer with drill-down and trash |
| `Ctrl+1` / `2` / `3` / `4` | Grid, List, Miller Columns, full-bleed Gallery (remembered per folder) |
| `Space` | Full-window Quick Look (`PageDown`/`PageUp` for PDF pages) |
| `F3` | Split view (detach either side into a new window from its header) |
| `Ctrl+T` / `Ctrl+Shift+D` / `Ctrl+Alt+W` | New tab (or click `+` in the top bar), duplicate tab, detach tab to new tiled window |
| `Ctrl+Shift+PgUp` / `PgDown` | Reorder tabs by keyboard |
| `Ctrl+Scroll` / `Ctrl+=` / `-` / `0` | Per-pane zoom (never stalls other windows) |
| `F2` / `Ctrl+S` | Inline rename (single) or batch rename sheet (multi); select by pattern |
| `Ctrl+Z` / `Ctrl+Shift+Z` | Multi-step Undo / Redo for copy, move, rename, new item, trash |
| `F9` / `Ctrl+I` / `Ctrl+,` | Toggle Places sidebar, Preview aside, Settings |

## Limitations

- **Requires `qs-rs`:** Does not run on stock upstream Quickshell; requires `qs-rs` (shipped with iNiR).
- **Wayland-first:** Designed for Wayland compositors (Niri, Umbriel and wlroots/Smithay compositors); X11 is unsupported.
- **Qt/QML memory floor:** Because it renders on Qt Quick (`qs-rs`), baseline RSS (~240–310 MB for the shared process) is higher than pure-GTK/C managers like Thunar.
- **Optional external tools for exotic formats:** AVIF, HEIC, JPEG XL, RAW images and PDF rendering rely on `magick` (ImageMagick) and `pdftoppm`/`pdfinfo` (poppler) when present, until `kimageformats` / `QtPdf` are bundled in `qs-rs`.
- **Remote mounts & secrets:** SFTP/SMB/FTP/WebDAV/NFS connections require `gio` and `gvfsd-fuse`; password storage depends on the desktop keyring.
- **Hardware gestures:** Touchpad swipe and long-press touch menus are implemented and tested synthetically, not yet tuned across all laptop touchpads.

## Install, update & build

### On iNiR (automatic, no commands needed)

iNiR delivers and updates iNiR Files automatically via `inir update` (and `inir setup extras`). To make it your system-wide default file manager (including browser "Show in folder" links), flip **Settings → Default file manager** inside the app.

### Standalone (prebuilt release, x86_64 & aarch64)

```sh
curl -fsSL https://raw.githubusercontent.com/snowarch/inir-files/main/install.sh | bash
```

Pass `--default` to also register it as the default folder handler and `org.freedesktop.FileManager1` service. Re-run the same command anytime to update atomically (or let `inir update` manage it).

### From source

```sh
# Build & run from checkout
make build
bin/inir-files [PATH]...

# Install for your user (no root needed)
make install PREFIX="$HOME/.local"

# Package a self-contained release tarball + SHA-256
make dist

# Run tests & QML check
make test
qs check -p shell.qml
# JSONL integration checks (requires ripgrep and an isolated D-Bus session)
dbus-run-session -- python3 tests/search_protocol.py
```

`make install` installs the launcher (`$(PREFIX)/bin/inir-files`), Rust engine (`$(PREFIX)/libexec/inir-files-core`), QML app (`$(PREFIX)/share/inir-files/`), `.desktop` entry, and D-Bus `org.freedesktop.FileManager1` service with `Exec=` rewritten to `$(BINDIR)/inir-files --service`. Standard `DESTDIR` is supported.

## Optional tools used when present

| Tool | Used for |
|---|---|
| `ffmpeg`, `ffprobe` or `ffmpegthumbnailer` | Video thumbnails and stream metadata (including HDR10/HLG/Dolby Vision) |
| `pdftoppm`, `pdfinfo` (poppler) | PDF page previews and document facts |
| `magick` (ImageMagick) | AVIF, HEIC, JPEG XL and camera RAW previews |
| `rg` (ripgrep) | Fast literal text search in non-binary files up to 50 MB |
| `plocate` | Optional indexed filename search (refresh the system index with `updatedb`) |
| `7z`, `bsdtar` | Archive inspection, compression (zip, 7z, tar.zst/xz/gz) and extraction |
| `udisksctl`, `gio` | Disk mounting/ejection and GVfs remote servers |
| `pkexec` (Polkit) | Open as Administrator elevated file helper |
| `wl-copy`, `wl-paste` | Wayland clipboard integration |

## License

GPL-3.0-or-later. See `LICENSE`.


### Search behavior

Name search is case- and accent-insensitive, with exact names and stems ahead of prefixes, word starts, substrings and fuzzy matches. Wildcards support `*` and `?`. Recursive searches skip heavy build and cache directories by default; enable **Heavy folders** to include them. Hidden entries follow the window's hidden-files setting. The indexed scope uses the existing plocate database for filenames; choose Home or a folder to search file contents with ripgrep. Name search retains up to 3,000 best matches by relevance. Content search is limited to 3,000 matches.

Use Up/Down to select a result, Enter to open it, Ctrl+Enter to open its folder in a new tab, and Alt+Enter to reveal it in its folder. Escape clears the query, then closes search.
