#!/bin/bash
# inside the container, with /q the quality directory and /corpus the corpus volume
set -e
cd /q; rm -rf ref diff; mkdir -p ref diff
gcc -O2 -w -o /tmp/thumbcmp tool/thumbcmp.c -ljpeg -lm
python3 -I tool/mkmap2.py /q
: > refstats.tsv
while IFS=$'\t' read -r stem size app proto; do
    src=$(ls /corpus/sets/quality/photos/ | grep -i "^$stem\." | head -1)
    printf '%s\t%s\t' "$stem" "$size" >> refstats.tsv
    /tmp/thumbcmp ref "/corpus/sets/quality/photos/$src" "$size" "$app" "$proto" "ref/${stem}_$size.jpg" >> refstats.tsv
    if [ "$size" != 360 ]; then
        /tmp/thumbcmp diff "$app" "ref/${stem}_$size.jpg" "diff/${stem}_${size}_app.jpg" 8
        /tmp/thumbcmp diff "$proto" "ref/${stem}_$size.jpg" "diff/${stem}_${size}_proto.jpg" 8
    fi
done < pairs.tsv
wc -l refstats.tsv
