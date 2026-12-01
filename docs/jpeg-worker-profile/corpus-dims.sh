#!/bin/bash
# Prints "WxH bytes" of every JPEG in the real card volume (histogram of the corpus).
docker run --rm -v shotwell-bench-camera-realuniq:/c:ro shotwell-bench:perf bash -c \
  'cd /c/DCIM/100REAL; for f in *.JPG; do printf "%s %s\n" "$(exiv2 "$f" 2>/dev/null | sed -n "s/^Image size *: //p" | tr -d " ")" "$(stat -c %s "$f")"; done'
