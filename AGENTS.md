# Agent Development Guide

A file for [guiding coding agents](https://agents.md/).

## Search

For any file search or grep in the current git-indexed directory, use fff tools.
Include the known directory or module in the first search. Use `definitions_only`
for declarations. Read more source only when the returned lines need context.

Use Context Mode for large outputs and repeated searches. Keep shell commands
unprefixed so RTK can condense supported commands automatically. If output is
incomplete or inconsistent, use `rtk bypass <command>` to inspect the original.

## Commits

Follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/).
Use `type: imperative summary` with a lowercase subject and no trailing period.
Choose the type by intent, such as `feat` for a feature, `fix` for a bug,
`test` for test changes or `docs` for documentation.

## Architecture

[docs/README.md](docs/README.md) is the plugin reference. Update it with behavior
or architecture changes. Keep the root README short.

- **[tree/model.scm](tree/model.scm)** owns pure Steel Scheme logic. Pass a
  reader to `flatten-tree` and work with entries, rows and drafts. Preserve
  literal paths through rendering. A reader returns `'()` for an empty
  directory and `#f` for a failed read.
- **[tree/fs.scm](tree/fs.scm)** owns directory iteration and creation. Check
  path components with directory entry types so links stay leaves. Check
  collisions against all entries and keep exclusive file creation.
- **[tree.scm](tree.scm)** owns Helix state and effects. Follow `tree` →
  `dispatch` → `act` for navigation and `after-open!` → `save-draft!` for
  creation. Guard editor changes by scratch document ID and focus. Keep
  cursor offsets in characters and use row paths for actions.

## Development

Put new decisions in the model with explicit inputs. Keep the editor adapter
small. Preserve the distinction between `redraw!` (reuse visible listings)
and `refresh!` (clear the cache). Keep expansion keyed by absolute path.
During a draft, preserve its original parent and validate both text boundaries
before writing. Automatic refresh cancels the draft and prompt together.

The cog is named `tree`. Helix loads `tree/tree.scm` from the cog root.
Keep the watcher dependency in `cog.scm` and the Nix source filter in
`package.nix` aligned with runtime imports.

## Pure Scheme tests

Run `bash tests/run.sh` from the repo root with `steel` on PATH. The runner
sets up temporary `tree` and `tests` cogs, changes into a fixture directory
and runs [tests/run.scm](tests/run.scm) in one Steel process.

1. Extend the relevant `tests/test-*.scm` module. For a new module, export
   its `test-*` function and add both the require and call to `tests/run.scm`.
2. Require `tree/tree/model.scm` and `tests/test-support.scm`. Use
   `(sample-rows (hash "/r/a" #t))` or inject a reader returning literal
   entries. Use `typed` to insert a name between a draft's prefix and suffix.
3. Assert the result with `(check actual expected "behavior")` or an error
   with `(check-error "message fragment" (lambda () ...))`. Test the rule
   directly, including a boundary case. For example, collapsing a branch
   should restore selection to its visible parent.

```scheme
(check (restore-index (sample-rows (hash)) "/r/a/c" 1)
       0 "select the collapsed parent")
```

Keep model tests in memory. For filesystem behavior, require `tree/tree/fs.scm`
and use `new-root` with a unique name in the runner's fixture directory.
Report skipped checks. Steel 0.8.2 lacks `#:exists 'error`, so the suite
skips empty-file creation on that CLI.

The suite exercises Scheme logic without loading Helix. For editor changes,
verify the affected interaction separately in Steelix and report what you
observed. Check focus, key handling, cursor placement or watcher timing as
appropriate to the change.
