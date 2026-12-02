#!/bin/bash
# develops each RAW sample to a full size JPEG (camera white balance, sRGB, 8 bit), and adds the 4 derived JPEGs
set -e
gcc -O2 -w -o /tmp/thumbcmp /q/tool/thumbcmp.c -ljpeg -lm
out=/corpus/sets/scenes/photos; rm -rf /corpus/sets/scenes; mkdir -p $out
for f in /corpus/samples/*; do
  case "$f" in *.json) continue;; esac
  b=$(basename "$f"); n=${b%.*}
  cp "$f" /tmp/$b
  dcraw_emu -w -o 1 -q 3 -Z /tmp/$n.ppm /tmp/$b > /dev/null 2>&1 || { echo "skip $b"; rm -f /tmp/$b; continue; }
  /tmp/thumbcmp ppm2jpg /tmp/$n.ppm $out/dev_$n.JPG 95
  rm -f /tmp/$n.ppm /tmp/$b
done
for f in /corpus/derived/*.JPG; do cp $f $out/prev_$(basename $f); done
ls -l $out | awk 'NR>1{print $5, $9}'
