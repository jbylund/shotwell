#!/bin/bash
# Inside the shotwell-bench:p8 image. Mounts: /w a checkout with third-party/xxhash, /p this directory, /corpus the
# corpus volume, /work a scratch volume. run.sh [proto options]: builds proto and runs it on set real3k.
set -e
gcc -O2 -w -o /tmp/proto /p/proto.c -I/w/third-party/xxhash $(pkg-config --cflags --libs glib-2.0 gexiv2-0.16 sqlite3) -ljpeg -lpthread -lm
find /corpus/sets/${SET:-real3k}/photos -type f | sort > /tmp/list.txt
out=${OUT:-/work/proto-out}; rm -rf $out
/tmp/proto "$@" /tmp/list.txt $out
