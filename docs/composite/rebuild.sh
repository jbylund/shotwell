#!/usr/bin/env bash
# Rebuild the local composite branch: upstream master plus every performance
# branch listed in MANIFEST, merged in order.
#
#   docs/composite/rebuild.sh            # rebuild joe/composite in ../shotwell-composite
#   docs/composite/rebuild.sh --push     # ... and force-push it to origin (mainline gets a plain push)
#   BENCH=0 docs/composite/rebuild.sh    # leave the bench harness stack out
#
# The branch is thrown away and rebuilt each time, so nothing is committed on
# it directly. Fix a change on its own branch, then rebuild. rerere remembers
# conflict resolutions between rebuilds.
#
# After the composite is built, the XXH3 stack (XXH3_STACK, in order, developed
# in $XXH3_WORKTREE with the last branch checked out) is rebased onto it, and
# joe/composite-xxh3 is pointed at its tip. That is the branch to build and run.
# The commit the stack currently sits on is recorded in git config
# (composite.xxh3-base); to start the stack, create the first branch from
# joe/composite and set that key to joe/composite's commit.
set -euo pipefail

REPO="$(git rev-parse --show-toplevel)"
BRANCH="${BRANCH:-joe/composite}"
WORKTREE="${WORKTREE:-$REPO/../shotwell-composite}"
BASE="${BASE:-upstream/master}"
XXH3_WORKTREE="${XXH3_WORKTREE:-$REPO/../shotwell-xxh3}"
XXH3_TIP_BRANCH="${XXH3_TIP_BRANCH:-joe/composite-xxh3}"
# mainline on the fork is upstream master plus one fork-only commit (joe/ci-deb: the workflow
# that builds a deb for each pull request). Upstream is merged into it, never rebased, so
# pushing mainline never needs a force.
CI_BRANCH="${CI_BRANCH:-joe/ci-deb}"
CI_WORKTREE="${CI_WORKTREE:-$REPO/../shotwell-ci}"
# Steps of the XXH3 migration (docs/xxhash-migration-plan.md), each on top of the previous one.
XXH3_STACK=(
  joe/xxh3/00a-content-hash
  joe/xxh3/00b-xxh3-binding
  joe/xxh3/01-schema
  joe/xxh3/02-lookups
  joe/xxh3/03-backfill
  joe/xxh3/04-parallel-hash
)

# Order matters only where branches touch the same code; stack tips pull in
# their whole chain.
MANIFEST=(
  # the CI commit that mainline carries (the deb workflow and its scripts)
  "$CI_BRANCH"
  # docs, test harness and this script (fork only, never for upstream)
  origin/joe/composite-tooling
  # import
  origin/joe/import-perf/08-pair-thumbnails-in-worker
  origin/joe/jpeg-turbo-thumbnails
  origin/joe/jpeg-turbo-raw-preview
  # the import pipeline components (C4 is part of C2's branch); the hash stage that uses them is the
  # last branch of XXH3_STACK
  origin/joe/import-pipeline/c2-block-reader
  origin/joe/gitlab/import-hierarchical-keywords
  # camera
  origin/joe/camera-pipeline/08-listing-look-ahead
  origin/joe/gitlab/pair-raw-jpeg-by-name
  # sorting / page switch
  # sorted-list-key-sort is a stack tip: it already contains skip-sorted-resort,
  # sorted-list-raw-pointers and exposure-time-integer-key. Do not list those
  # again (the same patch on a different base conflicts with itself).
  origin/joe/gitlab/sorted-list-key-sort
  origin/joe/gitlab/thumbnail-filename-key
  origin/joe/gitlab/view-filter-leak
  origin/joe/gitlab/skip-unchanged-filter-refresh
  # properties pane
  origin/joe/gitlab/properties-revealer
  origin/joe/gitlab/properties-debounce
  # library monitor
  origin/joe/gitlab/discovery-snapshot
  origin/joe/gitlab/find-match-index
  # fixes
  origin/joe/gitlab/metadata-loop-5048
)
# The bench harness (-Dbenchmark, off by default) is in by default: the XXH3 work is measured with it.
if [[ "${BENCH:-1}" == 1 ]]; then
  MANIFEST+=(origin/joe/import-perf/bench-6-overlay)
fi

cd "$REPO"
git config rerere.enabled true
git config rerere.autoUpdate true
git fetch upstream
git fetch origin

if [[ -d "$CI_WORKTREE" ]]; then
  git -C "$CI_WORKTREE" merge --no-edit "$BASE"
else
  git worktree add "$CI_WORKTREE" "$CI_BRANCH"
  git -C "$CI_WORKTREE" merge --no-edit "$BASE"
fi

if [[ -d "$WORKTREE" ]]; then
  git -C "$WORKTREE" merge --abort 2>/dev/null || true
  git -C "$WORKTREE" checkout --detach "$BASE"
else
  git worktree add --detach "$WORKTREE" "$BASE"
fi
git -C "$WORKTREE" checkout -B "$BRANCH" "$BASE"

for ref in "${MANIFEST[@]}"; do
  echo "== merging $ref"
  if ! git -C "$WORKTREE" merge --no-ff -m "composite: merge ${ref#origin/}" "$ref"; then
    # rerere may have replayed a recorded resolution; if nothing is left
    # unmerged, commit it. Otherwise stop so a new resolution gets recorded.
    if [[ -z "$(git -C "$WORKTREE" diff --name-only --diff-filter=U)" ]]; then
      git -C "$WORKTREE" commit --no-edit
    else
      echo "!! conflict merging $ref; resolve in $WORKTREE (no conflict markers left!), git add, git commit, then re-run" >&2
      exit 1
    fi
  fi
done

echo "== $BRANCH is $(git -C "$WORKTREE" rev-parse --short HEAD), $(git -C "$WORKTREE" rev-list --count "$BASE"..HEAD) commits over $BASE"

# Rebase the XXH3 stack onto the new composite.
xxh3_tip=""
if old_xxh3_base="$(git config --get composite.xxh3-base)"; then
  new_base="$(git -C "$WORKTREE" rev-parse "$BRANCH")"
  tip_branch="${XXH3_STACK[${#XXH3_STACK[@]}-1]}"
  if [[ "$(git -C "$XXH3_WORKTREE" rev-parse --abbrev-ref HEAD)" != "$tip_branch" ]]; then
    echo "!! $XXH3_WORKTREE must have $tip_branch checked out" >&2
    exit 1
  fi
  echo "== rebasing the XXH3 stack onto $(git rev-parse --short "$new_base")"
  if ! git -C "$XXH3_WORKTREE" rebase --update-refs --onto "$new_base" "$old_xxh3_base"; then
    echo "!! conflict rebasing the XXH3 stack; resolve in $XXH3_WORKTREE, git rebase --continue, then set" >&2
    echo "!! git config composite.xxh3-base $new_base" >&2
    exit 1
  fi
  git config composite.xxh3-base "$new_base"
  git branch -f "$XXH3_TIP_BRANCH" "$tip_branch"
  xxh3_tip="$XXH3_TIP_BRANCH"
  echo "== $XXH3_TIP_BRANCH is $(git rev-parse --short "$XXH3_TIP_BRANCH"), $(git rev-list --count "$new_base..$XXH3_TIP_BRANCH") commits over the composite"
fi

if [[ "${1:-}" == "--push" ]]; then
  git push origin "$CI_BRANCH" "$CI_BRANCH:mainline"
  git push --force-with-lease origin "$BRANCH"
  if [[ -n "$xxh3_tip" ]]; then
    git push --force-with-lease origin "$XXH3_TIP_BRANCH" "${XXH3_STACK[@]}"
  fi
fi
