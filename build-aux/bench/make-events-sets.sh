#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus sets of photos with chosen dates, for the import's events (the day of an event runs from 04:00 to
# 03:59:59 the next day, local time). Each file is a copy of one small JPEG of lib60k with its own
# Exif.Photo.ImageUniqueID, so no two have the same contents:
#
#   events-span    3,000 photos over 1,000 days, at random times
#   events-day     2,000 photos of one event's day (2022-06-15 04:00:00 to 2022-06-16 03:59:59), at random times
#   events-edges   groups of photos at the edges of a day, 8 of each kind, each group in its own folder:
#                    times around 04:00, a photo before 04:00 next to later ones, the days the clocks change in
#                    Europe (the last Sundays of March and October), and photos whose only date is an XMP date
#                    with a fraction of a second, in UTC and at +01:00
#
# The folder walk does not sort, so the photos come in the order of the folders on the disk; the groups of a kind
# have their photos in several orders.
#
#   build-aux/bench/make-events-sets.sh
set -euo pipefail

image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -i -v "$corpus_volume:/c" "$image" python3 -I - <<'EOF'
import datetime as dt, os, random, shutil, subprocess

TEMPLATE = "/c/sets/lib60k/photos/DCIM/2010-01/IMG_000000.JPG"
EXIF_DATES = ("Exif.Photo.DateTimeOriginal", "Exif.Photo.DateTimeDigitized", "Exif.Image.DateTime")
count = 0

def put(path, when=None, xmp=None):
    """A copy of the template at `path`, dated `when` (EXIF, whole seconds), or only by the XMP date `xmp`."""
    global count
    count += 1
    os.makedirs(os.path.dirname(path), exist_ok=True)
    shutil.copyfile(TEMPLATE, path)
    cmd = ["exiv2", "-M", "set Exif.Photo.ImageUniqueID events%08d" % count]
    if xmp is None:
        stamp = when.strftime("%Y:%m:%d %H:%M:%S")
        cmd += sum((["-M", "set %s %s" % (tag, stamp)] for tag in EXIF_DATES), [])
    else:
        cmd += sum((["-M", "del %s" % tag] for tag in EXIF_DATES), [])
        cmd += ["-M", "set Xmp.exif.DateTimeOriginal %s" % xmp]
    subprocess.run(cmd + [path], check=True)
    os.utime(path, (1700000000, 1700000000))

def fresh(name):
    root = "/c/sets/%s/photos" % name
    shutil.rmtree("/c/sets/%s" % name, ignore_errors=True)
    return root

rng = random.Random(20261206)

root = fresh("events-span")
start = dt.datetime(2018, 1, 1)
for i in range(3000):
    when = start + dt.timedelta(days=rng.randrange(1000), seconds=rng.randrange(86400))
    put("%s/DCIM/%03d/IMG_%05d.JPG" % (root, 100 + i % 10, i), when)

root = fresh("events-day")
start = dt.datetime(2022, 6, 15, 4, 0, 0)
for i in range(2000):
    put("%s/DCIM/%03d/IMG_%05d.JPG" % (root, 100 + i % 4, i), start + dt.timedelta(seconds=rng.randrange(86400)))

def last_sunday(year, month):
    day = dt.date(year, month + 1, 1) - dt.timedelta(days=1)
    return day - dt.timedelta(days=(day.weekday() + 1) % 7)

root = fresh("events-edges")
for k in range(8):
    d = dt.datetime(2023, 1, 10) + dt.timedelta(days=12 * k)
    at = lambda days, h, m=0, s=0: d + dt.timedelta(days=days, hours=h, minutes=m, seconds=s)
    groups = {
        # around 04:00 of one date, and the evening before
        "boundary": [at(0, 3, 59, 58), at(0, 3, 59, 59), at(0, 4), at(0, 4, 0, 1), at(-1, 22), at(0, 12)],
        # before 04:00 on the next date (the same day as the evening), and before 04:00 of the same date (the day
        # before)
        "late-early": [at(3, 10), at(3, 9), at(4, 3), at(3, 3, 30), at(3, 5)],
        # two photos a second apart across 04:00, and one an hour later
        "across": [at(6, 3, 59, 59), at(6, 4), at(6, 5)],
    }
    for year, month in ((2019 + k, 3), (2019 + k, 10)):
        sunday = dt.datetime.combine(last_sunday(year, month), dt.time())
        on = lambda days, h, m=0, s=0: sunday + dt.timedelta(days=days, hours=h, minutes=m, seconds=s)
        # 02:30 does not exist on the last Sunday of March in Europe, and comes twice on the one of October
        groups["dst-%02d" % month] = [on(0, 1, 59, 59), on(0, 2, 30), on(0, 3), on(0, 3, 59, 59), on(0, 4),
                                      on(-1, 23), on(1, 3, 59, 59), on(1, 4)]
    for kind, times in groups.items():
        for j, when in enumerate(times):
            put("%s/%s-%d/IMG_%02d.JPG" % (root, kind, k, j), when)
    # an EXIF photo makes the day's event; then XMP dates: in the last second of that day, just after its end, and
    # an ordinary one with a fraction
    x = d + dt.timedelta(days=9)
    put("%s/xmp-%d/IMG_00.JPG" % (root, k), x + dt.timedelta(hours=10))
    nxt = (x + dt.timedelta(days=1)).strftime("%Y-%m-%d")
    # (an XMP date without a zone gives no time at all: GLib's from_iso8601() needs a zone; in UTC the "Z" ones are at
    # the edge, and in Europe/Berlin, in winter, the "+01:00" ones)
    day = x.strftime("%Y-%m-%d")
    xmps = [nxt + "T03:59:59.5", nxt + "T04:00:00.25", day + "T12:00:00.5"]
    for j, xmp in enumerate([s + zone for zone in ("Z", "+01:00") for s in xmps]):
        put("%s/xmp-%d/IMG_%02d.JPG" % (root, k, j + 1), xmp=xmp)

for name in ("events-span", "events-day", "events-edges"):
    n = sum(len(f) for _, _, f in os.walk("/c/sets/%s/photos" % name))
    print("%s: %d files" % (name, n))
EOF
