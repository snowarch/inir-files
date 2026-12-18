# Measuring Files

## Sorting 10,000 photos on 2026-12-18

Run `dbus-run-session -- python3 tests/bench.py --sort` with `TMPDIR` on the filesystem under test.
These are full JSONL list requests on local ext4, including decoding. Each column shows two runs
in milliseconds, each the median of nine after warm-up. The runs alternated candidate, baseline,
baseline, candidate. Each reply was checked against the entire expected sequence after timing.

| Filename prefix and sort | 4d2c665 | Cached sort keys |
|---|---:|---:|
| Foto by name | 75.09 / 73.93 | 54.97 / 58.59 |
| Foto by extension | 87.64 / 86.26 | 53.54 / 59.36 |
| Álbum-東京-Ñoño by name | 128.85 / 126.30 | 65.03 / 67.12 |
| Álbum-東京-Ñoño by extension | 149.94 / 145.78 | 64.87 / 65.50 |

This trades temporary space proportional to the number of entries for folding names and extensions
once per entry. The keys are released before the reply. This test measures neither peak memory nor cold disk latency.

## Local run on 2026-12-13

Run from the repository root with Rust, Python 3, D-Bus and qs-rs installed.

```sh
make build
dbus-run-session -- python3 tests/bench.py
python3 tests/folder_filter.py
```

The benchmark starts the optimized core with an isolated home and cache. It creates 9,999 empty numbered JPEG filenames and one `HomePane.qml` in a temporary folder. Each operation gets one warm-up and nine timed requests. The clock runs through the decoded reply or final event. The folder uses tmpfs on this machine. A physical disk, network share or different CPU load can change the results.

| Operation (ms) | v0.2.4 (ed3c8d9) | 33aa2f3 run 1 | Run 2 | Run 3 |
|---|---:|---:|---:|---:|
| List by name | 87.96 | 60.00 | 51.34 | 51.67 |
| Fuzzy name search | 4.26 | 5.42 | 5.98 | 5.37 |
| Disk space | 16.10 | 14.17 | 14.48 | 13.71 |

The README reports the median of the three development runs. The baseline was one run of the same script. Search was slower in these samples. The listing changes avoid copying the entire response and allocating strings for numeric runs during sorting.

The separate offscreen test uses qs-rs 0.1.18. It applies five successive prefixes of `arbol` to 5,000 accented names and one nonmatch. It measured 18–19 ms for the five edits together, previously 89–95 ms. This exercises the QML model without painting or waiting for keyboard input. It also checks selection, file picker filters and cache invalidation.

## Media workload

Pass the fixture directory as the last argument to `tests/bench.py`. Under `fotos/` put 1,000 JPEGs at 4000×3000, 200 PNGs at 1920×1080 and 30 six-second MP4s at 1920×1080. Under `exif/` put 60 JPEGs with embedded 320×240 previews. Use an otherwise empty directory for each set. The driver requests large thumbnails in sorted batches of 100 and validates every reply. Three independent caches yielded 175.1, 178.6 and 177.6 thumbnails per second on the mixed set.

## Memory snapshot

With a 560×575 window showing Disk space over a 120-entry list, the QML process used 274 MiB RSS and 173 MiB PSS. The Rust core used 10.5 MiB RSS and 7.7 MiB PSS. These are separate readings from `/proc/PID/smaps_rollup` under nested Niri at 1× with LocalSend off. RSS includes shared pages. Compare the same view and runtime when investigating changes.
