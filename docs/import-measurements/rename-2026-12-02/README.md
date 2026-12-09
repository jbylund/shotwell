# What naming and registering on the main thread costs (2026-12-02)

The measurement behind the main-thread budget of item 7 of `docs/import-v2-structure-goal.md`. If the workers write each file into a staging directory, the main thread has to give every file it keeps its final name, in the order of the files. `renamebench.vala` does exactly those steps and times them per file:

1. Make the date folder (`make_directory_with_parents()`, with `EXISTS` ignored).
2. Move the staged master to a unique name in that folder.
3. For a pair or a RAW file with a development, the same for the second file.
4. Rename 3 staged thumbnails to the names of the photo's id.

There are two ways to claim the name:

- `replace`: what `claim_file()` gives today, where `File.create()` makes an empty file and the staged file is renamed over it.
- `link`: `link()` to the final name, which fails if the name exists (so the next suffix is tried), then `unlink()` of the staged name.

## How to run

From this folder, under the bench lock, with the work volume:

```sh
docker run --rm -v "$PWD:/rb" -v shotwell-bench-work:/work shotwell-bench:p8 sh /rb/run-sizes.sh
docker run --rm -v "$PWD:/rb" -v shotwell-bench-work:/work shotwell-bench:p8 sh /rb/run-small.sh
```

- `run-sizes.sh`: files of real size that are not flushed, as just after a worker wrote them. That is 4 MB JPEGs (400 files), and 25 MB RAW files with a 4 MB second file (100 files). Each claim, 3 rounds, interleaved. It writes about 8 GB per round and claim, about 3 GB at a time, and deletes it after.
- `run-small.sh`: small files, with an empty library and with 100,000 photos and their thumbnails already there, `replace` only.

## Results

Machine load was about 3. Both runs were inside the Docker Desktop VM, on ext4.

`results-sizes.jsonl` (mean µs per file, 3 rounds):

| Case | `replace` | `link` |
|---|---:|---:|
| JPEG: master + 3 thumbnails | 42.3 to 43.8 | 28.4 to 30.4 |
| RAW + camera JPEG + 3 thumbnails | 54.8 to 56.3 | 30.6 to 32.0 |
| RAW + development + 3 thumbnails | 53.2 to 57.4 | 30.5 to 32.7 |

The p50 is 17 to 21 µs with `link` and 29 to 45 µs with `replace`. The p99 is 300 to 680 µs for both, and the largest single file took 0.9 ms.

`results-small.jsonl` (`replace`): 39 to 49 µs per JPEG and 53 to 63 µs per pair. A library of 100,000 photos adds about 5 µs. This run was made with an earlier version of `renamebench.vala` (1-byte files, flushed before the timed part). `run-small.sh` now runs the current version with empty files.

For comparison, `simp-final` spends this much main-thread time per file: `real3k` 270 µs, P8 (3,000 into 100,000) 650 µs, `raw600` 925 µs, `rawjpeg600` 1,377 µs. The completion callback of the thumbnail writer, which item 7 removes, costs under 1 µs per file (`main_thumbnail_writer_completed`, 1.45 ms for 3,000 files).

## Not shown by these numbers

- **The cost of renaming over a file.** The work volume is mounted with `noauto_da_alloc`, as the first line of `results-sizes.jsonl` shows. On a default ext4 (`auto_da_alloc`), renaming over an existing file starts the writeback of the new file's data, so `replace` would cost more there than here. `link` never renames over a file.
- **Network file systems.** These are not measured: see "Known risk" in the goal doc.
- **The real code.** These are the system calls alone, without the work of the import around them (GIO objects in the import's code, the date pattern from `Config`, the tombstone lookup). The budget of item 7 (limit +50 µs, target +35 to 40) leaves room for that.
