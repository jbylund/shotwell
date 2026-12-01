#!/usr/bin/env python3
# Per-stage CPU breakdown (ms per photo) of the JPEG import from `perf script` dumps (gz).
#   stages.py results/warm-perf-1.script.gz [more.gz ...]     (6000 photos)
# Each cpu-clock sample is put in exactly one stage: the first rule whose function name is in
# the sample's stack (leaf to root) wins, so rules go from the most specific to the most general.
# Processes: the shotwell process is the one that has a thread called "shotwell" (main thread);
# every other process that has samples in glycin-image-rs is a glycin loader process.
import collections, gzip, re, statistics, sys

HZ, PHOTOS = 999.0, 6000
head = re.compile(r'^(\S.*?)\s+(\d+)/(\d+)\s+([\d.]+):')
frame = re.compile(r'^\s+([0-9a-f]+)\s+(.*)\s+\((.*)\)$')

RULES = [  # (function name in the stack, stage)
    ('glycin_reader_real_unscaled_read', 'thumbnails: glycin frame -> pixbuf (client side)'),
    ('glycin_reader_real_scaled_read', 'thumbnails: scale full-size image (HYPER) to 2xBIG'),
    ('thumbnail_cache_generate_for_photo', 'thumbnails: rotate + scale 2xBIG to 3 sizes (HYPER)'),
    ('thumbnail_cache_save_thumbnail', 'thumbnails: write (glycin encode client side + file)'),
    ('library_files_duplicate', 'copy to library'),
    ('md5_file', 'md5 of the source (feeder)'),
    ('photo_metadata_real_read_from_file', 'exiv2 metadata read'),
    ('glycin_reader_real_read_metadata', 'glycin metadata read'),
    ('photo_file_interrogator_interrogate', 'sniff / interrogate (rest)'),
    ('photo_prepare_for_import', 'prepare_for_import (rest)'),
    ('prepared_file_import_job_real_execute', 'import job (rest)'),
    ('thumbnail_writer_job_real_execute', 'thumbnail writer job (rest)'),
    ('prepare_files_job_real_execute', 'feeder (rest)'),
]

def parse(path):
    cur = None
    with gzip.open(path, 'rt', errors='replace') as f:
        for line in f:
            m = head.match(line)
            if m:
                if cur: yield cur
                cur = (m.group(1), int(m.group(2)), int(m.group(3)), [])
                continue
            m = frame.match(line)
            if m and cur: cur[3].append((m.group(2).strip(), m.group(3)))
    if cur: yield cur

def leaf(frames):
    for sym, dso in frames:
        if dso != '[unknown]': return sym, dso
    return '[kernel]', '[kernel]'

def one(path):
    rows = list(parse(path))
    main_pids = {pid for comm, pid, tid, fr in rows if comm == 'shotwell' and tid == pid}
    loader_pids = {pid for comm, pid, tid, fr in rows if pid not in main_pids
                   and leaf(fr)[1].endswith('glycin-image-rs')}
    out = collections.Counter()
    for comm, pid, tid, fr in rows:
        if pid in loader_pids:
            sym, dso = leaf(fr)
            if 'jpeg_encoder' in sym: k = 'loader: JPEG encode (jpeg_encoder)'
            elif 'zune' in sym or 'gufo' in sym: k = 'loader: JPEG decode (zune_jpeg)'
            elif dso.endswith('libc.so.6') or dso == '[kernel]': k = 'loader: memory / shared memory copies (libc, kernel)'
            else: k = 'loader: other'
            out[k] += 1
        elif pid in main_pids:
            if tid == pid:
                out['shotwell main thread (UI, DB, collections)'] += 1
                continue
            names = {s for s, d in fr}
            for fn, stage in RULES:
                if fn in names:
                    out['shotwell: ' + stage] += 1
                    break
            else:
                out['shotwell: other (glycin client threads, GLib, idle spin)'] += 1
        else:
            out['other processes'] += 1
    return {k: v / HZ * 1000 / PHOTOS for k, v in out.items()}

runs = [one(p) for p in sys.argv[1:]]
keys = sorted({k for r in runs for k in r}, key=lambda k: -statistics.mean(r.get(k, 0) for r in runs))
tot = [sum(r.values()) for r in runs]
print('%-62s %8s %8s %8s %6s' % ('stage (CPU ms per photo)', 'mean', 'min', 'max', 'share'))
for k in keys:
    v = [r.get(k, 0) for r in runs]
    print('%-62s %8.2f %8.2f %8.2f %5.1f%%' % (k, statistics.mean(v), min(v), max(v), 100 * statistics.mean(v) / statistics.mean(tot)))
print('%-62s %8.2f %8.2f %8.2f' % ('TOTAL CPU (all processes)', statistics.mean(tot), min(tot), max(tot)))
