# tree.hx architecture decisions

**Accepted design · 2026-12-28**

Keep the searchable Helix scratch document. Load directories on demand,
collect creates and deletes in an editable sketch, and review them as one
batch. Rename and move remain explicit commands. Git supplies worktree status
and colors. The [plugin reference](README.md) describes the current workflow,
runtime requirements and limitations.

## Scope and sources of truth

The visible root is the Helix working directory, even when it lies below the
worktree root. Browsing, search, expansion, dotfile filtering, refresh and
opening files work everywhere. Create, delete, rename and move require a
verified Git worktree. A bare repository or failed discovery gives the user
a read-only explorer.

Three sources answer different questions.

| Question | Authority |
| --- | --- |
| What exists at this path? | A fresh filesystem read, including hidden entries, ignored files, empty directories and links |
| What did the user ask to change? | The original rows and the user's explicit edits in the sketch |
| What has changed relative to the index and HEAD? | Git status, including changes made outside tree.hx |

This distinction matters most for deletion. A file can disappear from the
view because a directory collapsed, a filter changed or a read failed. A file
can also appear on disk after the user started editing. None of these events
expresses a request to delete a file.

## Session and module boundaries

Keep the existing Scheme modules. Pass explicit data into the model so its
decisions can be exercised without Helix or a real repository.

| Module | Responsibility |
| --- | --- |
| [tree.scm](../tree.scm) | Own the session, editor hooks, key handling, focus, prompts, jobs and painting. Coordinate one writer. |
| [tree/model.scm](../tree/model.scm) | Project listings into rows, restore selection, track the sketch and derive a validated plan without side effects. |
| [tree/fs.scm](../tree/fs.scm) | Read entries, run subprocesses, check paths and preconditions, and perform filesystem operations. |
| [tree/git.scm](../tree/git.scm) | Parse Git output, resolve worktree-relative paths and derive direct status, directory summaries and missing tracked entries. |

A session belongs to one scratch document and root. It owns the directory
index, expansion set, visible rows, worktree identity, Git snapshot and active
jobs. Its editing states are browse, edit, review and applying. Rename and
move prompts start from browse. Keep prompt input attached to its owning
state so cancellation also dismisses the prompt.

Tag asynchronous work with the session generation and the revision of the
data it reads. Reject obsolete results after a root switch, close, newer read
or mutation. Only the editor thread may paint, and only into the live,
focused scratch with the expected document ID. Queue updates while unfocused.

## Index directories on demand

Read the root first. A full inventory would make opening the tree depend on
the size of every collapsed branch. Git's index also omits entries the
explorer needs, including empty directories and ignored files.

- Key listings and expansion by absolute path. Store each listing's revision,
  freshness, direct children, name lookup, sorted order and escaped names.
  Keep a failed read distinct from a successful empty listing.
- Pin visible listings and those referenced by an edit. Bound the cache of
  collapsed branches and revalidate them on expansion. Preserve remembered
  expansion independently of cache eviction.
- Give each visible row a literal path, parent, kind, depth, display label and
  visible subtree boundary. Placeholders retain their parent. Use character
  offsets for Helix selections. Filesystem actions always use literal paths.
- Recompute the affected span on expansion or collapse. Filter cached entries
  when dotfile visibility changes. Accumulate rows in one traversal and
  reverse once. Start with one join of prepared labels and one guarded paint.
  Measure rope replacement and highlighting before adding range patches.

Preserve the distinction between `redraw!`, which reuses listings, and
`refresh!`, which invalidates them. Reserve full refresh for explicit reload
and recovery. Coalesce watcher paths by affected parent and reread those
listings. Content-only changes can invalidate Git status without changing the
tree structure. Retain a budgeted timestamp check for visible directories
because the current watcher can miss creation and removal.

During editing, queue invalidations and defer repaint. Preserve the sketch
across unrelated writes, focus changes and Git updates. Reconcile affected
paths before applying. Restore selection by path, then nearest visible
ancestor, then nearby row.

## Compare the sketch with its baseline

At the first edit, freeze the original row identities and display order.
Keep IDs in Scheme so the scratch stays searchable and free of internal
identifiers. The initial workflow uses existing parents and freezes expansion
and filtering until the sketch is resolved. Users can prepare multiple
branches before editing and move or search between them.

1. Native `o` and `O` allocate a creation slot with a fixed parent using the
   [existing placement rules](README.md#create-one-entry). A trailing slash
   requests a directory. Indentation cannot redirect the operation.
2. A validated whole-row `xd` records the original row ID. Removing a new slot
   cancels its creation. Removing a directory hides its visible descendants
   and records one recursive target.
3. On `:w` or `:w!`, compare the sketch with the baseline. Each surviving new
   slot yields a create. Only explicitly removed original IDs yield deletes.
   Reject unaccounted edits, ambiguous undo or paste, changes to existing
   labels, duplicate targets, replacement at the same path and creation
   beneath a deleted parent. A bang never authorizes overwrite.
4. Show one review grouped by operation with exact root-relative paths and
   recursive scope. Escape returns to editing. Confirming authorizes that
   plan. Canceling the sketch restores the view and incorporates queued
   changes.

For example, deleting `src/old.scm` and adding `src/cache.scm` requests a
deletion and an empty file. If a build creates `src/generated.scm` meanwhile,
that path stays outside the plan. Two identically displayed filenames under
different parents remain distinguishable by their original IDs.

Keep structural edits tied to known commands. Steelix's document-change hook
provides the old rope and document ID. Use it as an invalidation signal and
verify the complete sketch before save. Arbitrary text diffs cannot reliably
recover row identity.

## Apply one reviewed batch

**One confirmation covers multiple filesystem operations. A failure can
leave a partially applied batch.** Keep the plan immutable during application
and record the outcome of each operation.

1. **Preflight.** Group fresh reads by parent. Verify worktree identity,
   canonical root, parent components, expected kinds and target identity
   where supported. Check collisions against all entries, including broken
   links. Reject open documents affected by removal and unsaved destinations.
   Protect Git metadata, including linked-worktree Git files. Treat nested
   worktrees and submodules as boundaries. Keep symlinks as leaves.
2. **Review recursive scope.** Enumerate the complete subtree on a worker,
   including hidden, ignored and collapsed entries. Provide a count and an
   inspectable manifest. An incomplete read blocks deletion. Revalidate the
   manifest before applying. Remove reviewed leaves and then empty directories
   bottom-up so a new child stops removal. The adapter uses `stat` to check
   identity and `rmdir` to remove only empty directories.
3. **Apply.** Recheck preconditions at use time. Create parents before children
   and perform independent creates before destructive actions. Preserve
   exclusive file creation. Stop at the first conflict or failure. Path and
   kind checks alone cannot detect a same-kind replacement or eliminate races
   between checking and using a path.
4. **Reconcile.** Report completed, failed and unattempted paths. Rescan
   affected parents, coalesce watcher events and request fresh Git status.
   Rebuild remaining intent against fresh state and review it again on retry.
   Never replay a completed deletion against a recreated path or automatically
   remove a newly created file as rollback.

### Rename and move

Keep `Space+r` for renaming one entry within its parent. Move uses a separate
destination selection. Resolve the sketch first. Pairing additions and
removals by order or similarity risks transferring contents between unrelated
paths. Explicit commands carry both endpoints and preserve the user's intent.

Reject overwrites, open buffers at or below either endpoint, and initially
cross-filesystem moves. Recheck on confirmation, remap expansion at path
component boundaries and select the destination after refresh.

## Git status and colors

Discover the worktree separately from reading status. Cache the verified
root for the session and recheck before mutation. A failed status query makes
previous colors stale. Preserve the sketch while rechecking eligibility.

- Run Git off the editor thread with literal arguments, optional locks disabled
  and both output streams drained. Use NUL-delimited porcelain v1 with rename
  detection. Preserve both status columns and both rename paths until projection.
- Start with `--untracked-files=normal`. Mark summarized directories as
  incomplete. On expansion, query visible children in bounded batches with
  literal pathspecs. An ignored child must not inherit an untracked marker.
  Resolve paths from the worktree root and test renames across the view root.
- Refresh on open, focus return, manual refresh, relevant event bursts and
  completed mutations. Debounce requests, allow one active job and coalesce
  follow-ups. Keep a slower focused fallback for Git changes without visible
  filesystem events. Skip unchanged projections.
- Store direct status separately from descendant summaries. A live directory
  with deleted children remains live. Reserve deleted rows for confirmed
  missing paths. Prefer a live entry when a staged deletion shares its path
  with an untracked recreation. Retire tracked deletion rows when Git clears
  them.
- Show pending counts and review details from the sketch. Use a short-lived
  result summary for changes Git cannot display, such as an empty directory
  or removal of an untracked file. Staging and commits remain external.

## Implementation and verification order

1. Improve row accumulation and listing reuse. Compare rendered text with
   the current model on wide, deep, hidden, unavailable and Unicode fixtures.
2. Introduce session generations, worktree eligibility, targeted refresh and
   bounded Git queries. Exercise stale jobs, linked worktrees and build bursts.
3. Add the pure sketch planner and review. Test duplicate labels, multiple
   parents, canceled slots, open buffers and concurrent changes. Verify rapid
   `xd:w`, paste, undo, focus and cursor behavior in Steelix.
4. Add one writer and failure recovery. Inject failures at each step and
   retry after recreating a completed path. Gate recursive batches on safe
   removal primitives. Add move independently.

Measure cold root display, warm toggle latency, editor-thread stalls, Git
work and retained memory separately. In isolated Steelix `6be323a8` model
benchmarks, rebuilding 5,000 in-memory sibling rows averaged 251 ms. Reverse
accumulation averaged 130 ms and joining prepared labels took about 1 ms.
These measurements exclude I/O, rope replacement, highlighting and paint.
They motivate caching prepared rows. Verify end-to-end latency in the editor.

## Design references

- [Oil.nvim](https://github.com/stevearc/oil.nvim/blob/master/lua/oil/mutator/init.lua)
  and [mini.files](https://nvim-mini.org/mini.nvim/doc/mini-files.html)
  use entry identity to interpret edits and coordinate filesystem actions.
- [oil.hx](https://github.com/Ra77a3l3-jar/oil.hx/blob/main/oil.scm)
  illustrates the ambiguity of pairing same-type removals and additions.
- [Fyler](https://github.com/FylerOrg/fyler.nvim/blob/main/doc/fyler.txt)
  associates asynchronous decorations with entries and view lifetime.
- [FileSentry](https://github.com/helix-editor/filesentry) coalesces events
  and rechecks filesystem state after notifications.
- [Git status](https://git-scm.com/docs/git-status) and
  [git rev-parse](https://git-scm.com/docs/git-rev-parse) define the status
  format and worktree discovery behavior.
