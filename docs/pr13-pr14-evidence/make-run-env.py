# Makes run-env.sh: a copy of build-aux/bench/run.sh with an extra option "--env NAME=VALUE" that
# is passed to the container (for the bench-only hooks of this evidence run). The bench directory
# is the argument. Usage: python3 -I make-run-env.py BENCH_DIR OUT_SCRIPT
import os, re, sys
bench, out = sys.argv[1], sys.argv[2]
s = open(os.path.join(bench, "run.sh")).read()
s = re.sub(r'^here=.*$', 'here="%s"' % os.path.abspath(bench), s, count=1, flags=re.M)
s = s.replace('        --keep) ', '        --env) env_extra+=(-e "$2"); shift 2 ;;\n        --keep) ', 1)
open(out, "w").write(s)
os.chmod(out, 0o755)
