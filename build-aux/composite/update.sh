#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# update.sh [--push]: brings the fork composite up to date with upstream (GNOME GitLab) and the fork's branches.
#
# Run it in the worktree that has the composite branch (joe/fork-composite) checked out. It:
#   1. fetches upstream and origin;
#   2. merges upstream master, then each branch of MANIFEST (next to this script), in order, into the composite;
#   3. fast-forwards the CI branch (joe/ci-deb, in CI_WORKTREE) to origin's mainline and merges upstream master into
#      it: the fork's mainline is upstream master plus the workflow that builds a deb for each pull request;
#   4. prints the upstream commits that came in, and each MANIFEST branch that upstream now has all of (git cherry:
#      no commit of it left), which can be taken out of MANIFEST;
#   5. with BUILD=1, builds the composite and runs its tests (build-aux/bench/build.sh --test, in Docker);
#   6. with --push, pushes the composite to origin, and the CI branch to origin's joe/ci-deb and mainline.
#
# Every step is a merge, so the branches only move forward and a push is never forced. rerere is on: a conflict
# that was resolved once is resolved the same way again and committed. Any other conflict stops the script; resolve
# it in the worktree, commit, and run the script again.
set -euo pipefail

push=0
[[ "${1:-}" == "--push" ]] && push=1

here="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
repo="$(git rev-parse --show-toplevel)"
branch="${BRANCH:-joe/fork-composite}"
upstream="${UPSTREAM:-upstream/master}"
ci_branch="${CI_BRANCH:-joe/ci-deb}"
ci_worktree="${CI_WORKTREE:-$repo/../shotwell-ci}"

cd "$repo"
if [[ "$(git branch --show-current)" != "$branch" ]]; then
  echo "!! this worktree has $(git branch --show-current) checked out, not $branch" >&2
  exit 1
fi
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "!! $repo has uncommitted changes" >&2
  exit 1
fi

git config rerere.enabled true
git config rerere.autoUpdate true
git fetch -q upstream
git fetch -q origin

# MANIFEST: one ref a line; blank lines and lines starting with # are skipped
manifest=()
while read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  manifest+=("$line")
done < "$here/MANIFEST"

before="$(git merge-base HEAD "$upstream")"

merge() {
  local dir="$1" ref="$2"
  echo "== $(git -C "$dir" branch --show-current): merging $ref"
  if git -C "$dir" merge-base --is-ancestor "$ref" HEAD; then
    echo "   already in"
    return
  fi
  if ! git -C "$dir" merge --no-ff --no-edit -m "composite: merge ${ref#origin/}" "$ref"; then
    if [[ -z "$(git -C "$dir" diff --name-only --diff-filter=U)" ]]; then
      git -C "$dir" commit --no-edit
    else
      echo "!! conflict merging $ref in $dir: resolve it (no conflict markers left), git add, git commit, run again" >&2
      exit 1
    fi
  fi
}

merge "$repo" "$upstream"
for ref in "${manifest[@]}"; do
  merge "$repo" "$ref"
done

if [[ ! -d "$ci_worktree" ]]; then
  git worktree add "$ci_worktree" "$ci_branch"
fi
if [[ -n "$(git -C "$ci_worktree" status --porcelain --untracked-files=no)" ]]; then
  echo "!! $ci_worktree has uncommitted changes" >&2
  exit 1
fi
git -C "$ci_worktree" merge --ff-only -q origin/mainline
merge "$ci_worktree" "$upstream"

echo "== upstream commits that came in"
git log --oneline --no-merges "$before..$upstream"
echo "== MANIFEST branches that upstream has all of (take them out of MANIFEST)"
for ref in "${manifest[@]}"; do
  if [[ -z "$(git cherry "$upstream" "$ref" | grep '^+')" ]]; then
    echo "   $ref"
  fi
done
echo "== $branch is $(git rev-parse --short HEAD), $(git rev-list --count "$upstream..HEAD") commits over $upstream"

if [[ "${BUILD:-0}" == 1 ]]; then
  build-aux/bench/build.sh --test "composite-$(git rev-parse --short HEAD)" HEAD
fi

if [[ "$push" == 1 ]]; then
  git push origin "$branch"
  git -C "$ci_worktree" push origin "$ci_branch" "$ci_branch:mainline"
fi
