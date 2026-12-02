#!/bin/bash
# Inside the shotwell-bench:p8 image (mounts as run.sh): the prototype with stages left out, 2 runs each.
set -e
gcc -O2 -w -o /tmp/proto /p/proto.c -I/w/third-party/xxhash $(pkg-config --cflags --libs glib-2.0 gexiv2-0.16 sqlite3) -ljpeg -lpthread -lm
find /corpus/sets/${SET:-real3k}/photos -type f | sort > /tmp/list.txt
for opts in "--threads 18" "--threads 18" "--threads 16" "--threads 24" "--threads 18 --copy" "--threads 18 --no-write" "--threads 18 --no-db" "--threads 18 --no-write --no-db" "--threads 18 --no-write --no-db --no-encode" "--threads 18 --no-write --no-db --no-encode --no-meta"; do
    echo "== $opts"; rm -rf /work/proto-out; /tmp/proto $opts /tmp/list.txt /work/proto-out | grep -E "files|CPU"
done
