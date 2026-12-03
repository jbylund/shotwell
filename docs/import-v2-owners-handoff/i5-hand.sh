#!/bin/bash
# i5-hand.sh: the developer changed by hand after the import (SHOTWELL_BENCHMARK_SET_DEVELOPER), own-base-dev against
# own-i5d; one thread for libraw so that SHOTWELL developments compare byte for byte
set -uo pipefail
S=/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad
k=SHOTWELL_BENCHMARK_SETTLE_MS=8000,OMP_NUM_THREADS=1
bash $S/own/matrix.sh own-base-dev own-i5d \
  "s1-n99-pairs:SHOTWELL_BENCHMARK_SET_DEVELOPER=SHOTWELL,$k" \
  "s1-n99-pairs:SHOTWELL_BENCHMARK_SET_DEVELOPER=EMBEDDED,RAW_DEVELOPER=SHOTWELL,$k" \
  "s1-n99-pairs:SHOTWELL_BENCHMARK_SET_DEVELOPER=CAMERA,RAW_DEVELOPER=SHOTWELL,$k" \
  "raw600:SHOTWELL_BENCHMARK_SET_DEVELOPER=CAMERA,RAW_DEVELOPER=EMBEDDED,$k" \
  "raw600:SHOTWELL_BENCHMARK_SET_DEVELOPER=EMBEDDED,RAW_DEVELOPER=SHOTWELL,$k"
