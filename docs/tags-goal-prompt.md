# The prompt for `/goal`

Paste what is between the lines.

---

Store the tags of Shotwell as rows, on your own branch from `joe/tags/storage` (the fork composite at `6f52467e`): make a worktree with `git worktree add ../shotwell-tags-NAME -b joe/tags/NAME origin/joe/tags/storage` from `~/scratch/shotwell`. The docs and the measurement scripts are on the branch `joe/startup2/tags` (worktree `~/scratch/shotwell-startup2`, also on the fork `origin`); read them from there, and copy the scripts you need into your worktree only after looking at `git diff`.

Start by reading, in this order: `docs/tags-goal.md` (what finished means, the order of the work, the decisions that are not yours, how to work, when to stop), then `docs/tags-plan.md` ("Facts", "Options", "Decided", "Recommendation"), then `docs/import-measurements/tags-2026-12-09/startup-phases-1m.md`, `trash-and-unselect-profile.md` and `composite-search-before-after.md` for the numbers.

This round is about structure, not speed. The end state the owner decided is S3 in one schema version (25 to 26): tags as a tree in their own table, a join table of memberships, only each photo's terminal tags stored and its ancestors implied, with the writers keeping that set terminal and nothing a user can see changed (the sidebar, the visible tags of every photo, what is written into the files, what removing a tag does). Speed should follow and is measured as a check, with a prediction written down before each measurement; nothing may get slower at 1,000,000 heavy photos.

You are done when every point of "Definition of done" in `docs/tags-goal.md` holds and is shown by a command or a number that you have written into `docs/tags-storage-notes.md` on your branch, or when you have stopped at a decision that is the owner's and said so. Work in the order of "The work": the checks and the snapshots first, before any change to the application; then S1 and S2 behaving as today; then S3; then report what start-up still builds for tags and ask before changing it. One structural change per commit, each with the unit tests and the fingerprint passing.

A normal push of your `joe/tags/...` branches to the fork `origin` is allowed; no force-push, and no pull request, issue or comment until the owner says so. Do not decide these yourself, ask: the rule for matching tag names in the new unique index, anything a user can see, anything that changes what is built at start-up or when, and a change in a file another session may be working in (`src/import/`, `TieredList`, `SortedList`, the layout). The per-photo signal connects, the `Thumbnail` objects and the events and folders branches at start-up are not part of this round. Another session may be editing the same worktree: check `git status` first, and leave changes that are not yours alone.

Finish with a final report: the checks and the numbers retaken against their baselines (with what the structure predicted for each), the docs brought up to date, and a plain list of what is not done or not checked.

---
