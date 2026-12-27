# iNiR Files

The native file manager of the **iNiR** desktop ecosystem. Built in QML on **qs-rs** (the iNiR runtime) over a multi-core Rust engine (`inir-files-core`).

![iNiR Files dark workspace with live Markdown preview](docs/shots/workspace-dark.webp)

<details>
<summary>Light mode & built-in Disk Space Analyzer</summary>

![iNiR Files light workspace with syntax-highlighted Rust preview](docs/shots/workspace-light.webp)
![Multi-core disk space analyzer](docs/shots/disk-space.png)

</details>

---

## Who it is for

- **iNiR users on Niri and Umbriel** who want a file manager that matches their desktop's palette, fonts, corners and motion without dragging in GTK or KDE theming mismatches.
- **Tiling-WM & keyboard-first users** who split, open/detach tabs into tiled windows in one click, jump with a command palette (`Ctrl+K`), and filter folders in memory (`Ctrl+/`).
- **Everyday LAN & system workflows** with built-in **LocalSend v2.1** nearby file sharing (auto-discovery, send & receive), **Open as Administrator** mode via Polkit (`pkexec`, GUI never runs as root), and a native XDG Desktop Portal file picker.
- **Media & code folders** that need fast thumbnails, a full-bleed photo gallery (`Ctrl+4`), Miller columns (`Ctrl+3`), rich previews (Markdown, code, PDF, video, audio, EXIF/HDR metadata) and an instant disk-space lens (`Ctrl+Shift+U`).

- **File conversion:** Right-click a supported file and choose **Convert to…**. Images use ImageMagick (`magick`), audio and video use FFmpeg, and office documents use LibreOffice when installed. Outputs keep the correct extension and never overwrite another file. Optionally move the original to the trash after a successful conversion. AppImages ask before running or granting execute permission.

## Language

Files follows the UI language selected in iNiR Settings when one is explicitly selected. In Automatic mode, or outside iNiR, it follows the session's message locale and language preferences (LC_ALL, LC_MESSAGES, LANG and LANGUAGE). Files ships all 18 iNiR UI languages. English is the source and fallback for languages without a catalogue. Date and number formats follow the system locale.

## Relation to iNiR

iNiR Files is a companion app of [iNiR](https://inir.space), not a hard-coupled shell panel:

- **Live visual sync:** Watches iNiR's generated `app-palette.json`, `app-look.json` and `theme-meta.json` (and falls back cleanly to neutral graphite + blue accent when run without iNiR). Scheme, wallpaper tint strength, font family, title/mono fonts, scale and corner rounding update live with zero restart.
- **The family's own style:** Files opens dressed as the iNiR family in use (Material, iRiS, Waffle, NiHiL or ANSi) and changes with it live: colours, shapes, typeface, icons and controls. **Settings → Style** keeps one of the five whatever the desktop wears.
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

## Measurements · 2026-12-13

Local development build after v0.2.4, Ryzen 7 5700G, Linux 7.3 x86_64, tmpfs. These times include transport and JSON decoding in the test client. They exclude window rendering.

| Workload | Median |
|---|---:|
| List and naturally sort 10,000 entries | **51.67 ms** (87.96 ms on v0.2.4) |
| Find `HomePane.qml` with `hpq` among the same entries | 5.42 ms |
| Analyze space and return the largest 80 of 10,000 entries | 14.17 ms |
| Generate 1,230 thumbnails at 256 px with a fresh cache | 177.6/s |
| First 60 thumbnails, mixed set / JPEGs with embedded thumbnails | 239.5 / 26.0 ms |

[Reproduce the measurements](docs/performance.md) for the core, the QML folder filter and the media fixture. The filter works on the current pane's listing. Back and Forward can reuse cached listings while the core checks them against disk.

## Highlights & shortcuts

### Built-in LocalSend v2.1
- **Auto-discovery on LAN:** Listens on UDP multicast `224.0.0.167:53317` with `SO_REUSEADDR`/`SO_REUSEPORT` (coexists cleanly with a standalone LocalSend app), plus a fast `/24` subnet scan and manual IP fallback.
- **Send from anywhere:** Right-click any files or folders → **Send via LocalSend**, drag and drop onto **LocalSend** in the sidebar, or open the **LocalSend** sheet (`Ctrl+K` → `LocalSend`). Supports PIN-protected receivers and preserves folder trees.
- **Receive safely:** Dual HTTPS/HTTP server (pure Rust `rustls` + self-signed SHA-256 cert) streams incoming files to disk with a live accept/decline dialog (or optional **Auto-accept** in Settings).

### Open as Administrator
- **Zero root GUI:** Authenticates once through your desktop Polkit agent (`pkexec`), runs a strictly scoped elevated file helper over a private pipe, and exits automatically on **Exit** or after 15 minutes idle.
- **Everywhere you need it:** Appears on permission-denied folders (such as `/root`), folder context menus, the `...` menu, Command Palette, and `admin:///path` in the path bar, with an amber warning banner while active.

### Views

- **Grid, list, columns and gallery** draw from one canvas that only holds what is on screen, so a folder of ten thousand files opens and scrolls like a small one.
- **Gallery** shows whole pictures in even rows under their months. **Show in groups** (`Ctrl+Shift+G`) does the same for any view, by date, name, kind or size, following the order.
- **List** opens folders in place with the arrows, lets you choose its columns with a right click on the header (artist, album, length, dimensions, access…) and can show the size of each folder. A folder of music brings its own columns.
- **Everything inside** (`Ctrl+Shift+E`) reads a folder and all its subfolders as one list, up to 20,000 files.

### Pictures, film and music

- **Quick Look** (`Space`) has a strip with the rest of the folder, zoom with the wheel, `+`, `-` and `0`, a slideshow (`S`) and full screen (`F`). `K` plays or pauses, `J` and `L` move through the film, `M` mutes.
- **Play here**, in the menu of a song, plays it and the ones after it while you go on through other folders. The bottom bar has the controls.

### Working with a large folder

**Ctrl+/** filters names in this pane. Type without accents, then use Down or Enter to select the first match or Up for the last. The icons beside it leave only pictures, videos, music or documents. Esc clears the filter and keeps visible selections. Entries hidden by the filter drop out of the selection.

**Ctrl+Shift+U** shows allocated file space on the current filesystem. The summary counts all immediate entries measured. The list shows the largest 80 and reports the space used by the rest. Inaccessible entries are flagged. Hard links share one allocation, assigned to the first child in filename order. Removing a link may leave the data on disk.

Use the arrows and Enter to inspect a folder or reveal a file. Backspace or Alt+Up returns to the parent within the scan. F5 scans again. Moving an item to the trash from this view refreshes the results when the job finishes.

### Search behavior

Name search is case- and accent-insensitive: exact names first, then prefixes, word starts, substrings and, last, initials and slips of the finger. Words may also name the folders above, a word after `-` is left out, and `*` and `?` are wildcards. The core ranks everything and answers with the best 2,000, so a sort or a filter never works on a partial list.

One row chooses where to look (this folder, Home or everywhere), whether to look inside files, and the kind, date and size; **More search options** holds this folder only, hidden files, caches and dependencies, recent searches and the order. *Everywhere* uses the existing plocate database for filenames. Text search reads plain text, PDF, OpenDocument, Office and EPUB files with ripgrep. `Ctrl+K` also finds files of your home by name.

Use Up/Down to select a result, Enter to open it, Ctrl+Enter to open its folder in a new tab, and Alt+Enter to reveal it in its folder. Escape clears the query, then closes search.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `Ctrl+K` / `Ctrl+P` | Command & Jump Palette (`Enter` open, `Ctrl+Enter` new tab, `Alt+Enter` new tiled window) |
| `Ctrl+/` | Filter the current listing by name |
| `Ctrl+F` | Search by name, wildcard or file contents (`ripgrep`); choose this folder, Home or everywhere; filter by kind, date and size; order results |
| `Ctrl+Shift+U` | Multi-core Disk Space Analyzer with drill-down and trash |
| `Ctrl+1` / `2` / `3` / `4` | Grid, List, Miller Columns, full-bleed Gallery (remembered per folder) |
| `Space` | Full-window Quick Look (`PageDown`/`PageUp` for PDF pages) |
| `Ctrl+Shift+G` / `Ctrl+Shift+E` | Show in groups, everything inside |
| `F3` | Split view (detach either side into a new window from its header) |
| `Ctrl+T` / `Ctrl+Shift+D` / `Ctrl+Alt+W` | New tab (or click `+` in the top bar), duplicate tab, detach tab to new tiled window |
| `Ctrl+Shift+PgUp` / `PgDown` | Reorder tabs by keyboard |
| `Ctrl+Scroll` / `Ctrl+=` / `-` / `0` | Per-pane zoom |
| `F2` / `Ctrl+S` | Inline rename (single) or batch rename sheet (multi); select by pattern |
| `Ctrl+Z` / `Ctrl+Shift+Z` | Multi-step Undo / Redo for copy, move, rename, new item, trash |
| `F9` / `Ctrl+I` / `Ctrl+,` | Toggle Places sidebar, Preview aside, Settings |
| `F1` / `Ctrl+?` | Every shortcut, with a search |

## Limitations

- **Requires `qs-rs`:** Does not run on stock upstream Quickshell; requires `qs-rs` (shipped with iNiR).
- **Wayland-first:** Designed for Wayland compositors (Niri, Umbriel and wlroots/Smithay compositors); X11 is unsupported.
- **Optional external tools for exotic formats:** AVIF, HEIC, JPEG XL, RAW images and PDF rendering rely on `magick` (ImageMagick) and `pdftoppm`/`pdfinfo` (poppler) when present, until `kimageformats` / `QtPdf` are bundled in `qs-rs`.
- **Remote mounts & secrets:** SFTP/SMB/FTP/WebDAV/NFS connections require `gio` and `gvfsd-fuse`; password storage depends on the desktop keyring.
- **Hardware gestures:** Touchpad swipe and long-press touch menus are implemented and tested synthetically, not yet tuned across all laptop touchpads.

## Install, update & build

### On iNiR

The iNiR base pins the Files bundle in `sdata/prebuilt.json`. Use `inir update` for the version on your channel. To make it your system-wide default file manager (including browser "Show in folder" links), flip **Settings → Default file manager** inside the app.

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
python3 tests/folder_filter.py
python3 tests/core_restart.py
```

`make install` installs the launcher (`$(PREFIX)/bin/inir-files`), Rust engine (`$(PREFIX)/libexec/inir-files-core`), QML app (`$(PREFIX)/share/inir-files/`), `.desktop` entry, and D-Bus `org.freedesktop.FileManager1` service with `Exec=` rewritten to `$(BINDIR)/inir-files --service`. Standard `DESTDIR` is supported.

## Optional tools used when present

| Tool | Used for |
|---|---|
| `ffmpeg`, `ffprobe` or `ffmpegthumbnailer` | Video thumbnails and stream metadata (including HDR10/HLG/Dolby Vision) |
| `pdftoppm`, `pdfinfo` (poppler) | PDF page previews and document facts |
| `magick` (ImageMagick) | Image conversion and AVIF, HEIC, JPEG XL and camera RAW previews |
| LibreOffice | Document conversion |
| `rg` (ripgrep) | Fast literal text search in non-binary files up to 50 MB |
| `plocate` | Optional indexed filename search (refresh the system index with `updatedb`) |
| `7z`, `bsdtar` | Archive inspection, compression (zip, 7z, tar.zst/xz/gz) and extraction |
| `udisksctl`, `gio` | Disk mounting/ejection and GVfs remote servers |
| `pkexec` (Polkit) | Open as Administrator elevated file helper |
| `wl-copy`, `wl-paste` | Wayland clipboard integration |

## License

GPL-3.0-or-later. See `LICENSE`.


### Translations

Files ships the same 18 UI locales as iNiR: Arabic, German, English, Latin American
Spanish, French, Hebrew, Hindi, Indonesian, Italian, Japanese, Kalaallisut (Greenlandic),
Korean, Brazilian Portuguese, Russian, Turkish, Ukrainian, Vietnamese and Simplified
Chinese. Date and number formats continue to follow the system locale.

Use `i18n/en_US.json` as the canonical key set. For new languages, add a matching
`i18n/<locale>.json` (e.g. `de_DE.json`); runtime discovery is automatic, with exact
locale, base language and same-language fallback. Use the application's file-manager
context, not a dictionary translation (e.g. *free* means available disk space, *case*
means letter case, and *trash* means recoverable deleted files). Keep product names,
commands, paths and numbered placeholders such as `%1` unchanged. Translate values,
never keys. Preserve the placeholders even if their order changes. For languages
with more than two plural forms, use natural count-neutral labels in both variants
(e.g. “Files: %1”), valid for all counts. Use complete messages, not fragments joined
in source.

Run `python3 tests/translations.py` for canonical source coverage, all locale keys
and placeholder/protected-term checks. With qs-rs installed,
`python3 tests/locale_discovery.py` exercises every shipped locale and an unknown
catalogue. Review affected UI at narrow window sizes, with long strings and RTL
text, especially destructive actions, permissions, filenames and storage labels.
The first-pass additional translations are machine-assisted and context-reviewed;
native-speaker corrections are welcome. The Chinese catalogue incorporates the
contribution in [iNiR #381](https://github.com/snowarch/iNiR/issues/381).

References: [Qt source translation guidance](https://doc.qt.io/qt-6/i18n-source-translation.html),
[Qt plural rules](https://doc.qt.io/qt-6/i18n-plural-rules.html), and
[GNOME localization practices](https://developer.gnome.org/documentation/guidelines/localization/practices.html).
