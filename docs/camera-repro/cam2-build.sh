#!/bin/bash
# Host side. Builds REF plus the bench hooks (and optional extra patches) as build NAME in the
# shotwell-bench-builds volume. The hooks are never committed: they are applied to a detached
# worktree .claude/worktrees/cam2-NAME, which is built as it is on disk.
#
#   docs/camera-repro/cam2-build.sh NAME REF [PATCH...]
#
# PATCH is a file name under docs/camera-repro/ (the hooks patch is always applied first).
# BUILD_SH can point at build-aux/bench/build.sh of the bench branch (the camera branches do not
# have it).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
repo="$(git -C "$here" rev-parse --path-format=absolute --git-common-dir | sed 's#/\.git$##')"
build_sh="${BUILD_SH:-$repo/.claude/worktrees/bench-5-glycin/build-aux/bench/build.sh}"
name="$1"; ref="$2"; shift 2
wt="$repo/.claude/worktrees/cam2-$name"
if [ -e "$wt" ]; then
    git -C "$wt" checkout -q --detach -f "$ref"
    git -C "$wt" reset -q --hard "$ref"
    git -C "$wt" clean -q -fd
else
    git -C "$repo" worktree add -q --detach "$wt" "$ref"
fi
git -C "$wt" apply "$here/cam2-hooks-b4963d49.patch"
for p in "$@"; do git -C "$wt" apply --recount "$here/$p"; done
exec "$build_sh" --no-benchmark "$name" "$wt"
