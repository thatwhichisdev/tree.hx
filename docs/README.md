# tree.hx reference

In tree.hx 0.2.0-dev, `:tree` opens the Helix working directory in a searchable
`*tree*` scratch document. The root is implicit. You see its children first,
then the contents of each directory you expand. In Git worktrees you can
review a batch of creates and deletes, rename entries and move them between
directories. Outside a worktree the tree is a read-only explorer.

[Installation](#installation) · [Usage](#usage) · [Batch editing](#batch-editing) ·
[Rename and move](#rename-and-move) · [Git status](#git-status) ·
[Automatic refresh](#automatic-refresh) · [Architecture](#architecture) ·
[Tests](#run-the-tests) · [Troubleshooting](#limits-and-troubleshooting)

## Installation

Tested on `nixosConfigurations.viva` (`aarch64-linux`) with the reference
`nixos-unstable` lock, Steelix `6be323a8` (embedded Steel `b4c8eb61`) and
helix-plugins-nix `31001111`. Check that your Helix build includes Steel.

Editing requires Git and compatible coreutils on PATH. The filesystem adapter
uses `stat -c`, `mkdir`, `rmdir` and `mv -T --update=none-fail` with literal
arguments. The Git worker redirects diagnostics to `/dev/null`.

Install the `tree` cog and
[helix-file-watcher](https://github.com/mattwparas/helix-file-watcher) with its
native library. Forge declares the dependency in `cog.scm`. For Home Manager,
see [Nix integration](#nix-integration). Add this line at the top level of your
Helix `init.scm` and restart Helix.

```scheme
(require "tree/tree.scm")
```

For Git and deletion colors, install [the query](../runtime/queries/tree-hx/highlights.scm)
under `$XDG_CONFIG_HOME/helix/runtime/queries/tree-hx/highlights.scm`.
The plugin registers the `tree-hx` language using Helix's bundled `diff`
grammar. See [Nix integration](#nix-integration) for the query and theme settings.

## Usage

Run `:tree` from any buffer. Repeat the command to refresh the existing tree.
For a shortcut, add `(o ":tree")` to your Space map in `init.scm`.

```text
▾ src/
  ▸ tests/
    main.rs
  .env
  latest @
  README.md
```

  | Normal mode in the tree | Action                                                                            |
  | ---                     | ---                                                                               |
  | Enter                   | Toggle a directory or open a regular file in this view                            |
  | Tab                     | Toggle a directory                                                                |
  | h                       | Collapse an open directory, otherwise select its parent if visible                |
  | l                       | Expand a directory or select its first visible child                              |
  | .                       | Toggle dotfiles and hidden directories, initially shown                           |
  | r                       | Reread visible expanded directories and restore selection                         |
| Space then r            | Rename the selected regular file or directory                                     |
| Space then m            | Move the selected entry to an existing directory                                  |
| o / O                   | Insert a new name below / above the cursor                                        |
| x then d                | Remove a whole row or cancel a new entry                                          |
| :w or :w!               | Review all pending creates and deletes                                            |
| q                       | Discard the sketch, otherwise close the tree                                      |

After opening a file, press **Ctrl+o** to jump back to the selected row. Helix
keeps its native jump history, so later jumps may take more than one press to
unwind. Use **q** in the tree to close it explicitly.

Use native movement, selections and `/`, `n`, `N`. Search sees only rendered
rows. Actions use the primary cursor. After a refresh, a missing entry falls
back to its nearest visible ancestor or a nearby entry. Directories sort first,
then other entries. Each group uses case-sensitive lexical order. Expansion is
remembered by absolute path until you change roots or reload the configuration.

## Batch editing

Expand the directories you want to work in before starting. The first edit
freezes the visible tree. Move and search normally between edits. Finish or
cancel the sketch before changing expansion, filters, root or existing names.

### Create one entry

Use **o** or **O**, type a single name, then press **Esc**. Add a trailing
slash for a directory. Repeat to create more entries.

On an expanded directory, **o** inserts its first child. **O** inserts a sibling
above it. Both keys create siblings on a collapsed directory. On `(empty)` or
`(hidden entries only)`, either key creates a child there.

Each insertion remembers its parent. Keep the indentation and existing rows
intact. Empty or whitespace-only names, `.`, `..`, control characters and
embedded slashes are invalid. Hidden entries and broken links reserve their
names. Create a new directory and save it before adding children to it.

### Delete entries

Select one whole line with **x** and press **d**. A new row disappears from
the sketch. A live file or directory becomes a pending deletion. Removing a
directory covers its entire subtree. Cancel new children first. You can
select several targets in succession. Direct deletion of links, special
files, unavailable directories and Git deletion rows is disabled.

### Review and apply

1. In normal mode type **:w**, **:write**, **:w!** or **:write!** and press
   **Enter**. The tree intercepts these commands while a sketch is active.
   The bang gives the same review and overwrite checks.
2. Review the root-relative paths. **+** creates an empty file or directory.
   **-** permanently deletes an entry. Recursive review includes hidden,
   ignored and collapsed children. Links inside a directory are removed as
   leaves. Use **j** and **k** to inspect the list and **h** and **l** to
   scroll along long paths.
3. Press **y** to apply, or **Esc** to return to the sketch. In the sketch,
   **q** discards all pending changes. There is no filesystem undo after save.

The plugin checks the worktree, parent paths, collisions, open buffers and
reviewed targets before writing. Close buffers for affected files and
descendants first. Git metadata and nested repositories are protected.
Unrecognized edits block saving. Correct the sketch or cancel with **q**.

A batch creates entries first and removes reviewed children before their
directories. One failure stops subsequent writes. Completed changes stay on
disk. Review remaining edits again before retrying. If a target changed,
cancel and start from a fresh view. Avoid concurrent replacement of paths
during application. Filesystem checks and writes are separate operations.

## Rename and move

Press **Space** then **r** in normal mode. Wait for `Rename:` in the status
line before typing. Steelix can drop keys sent in the same burst as the
shortcut while it runs the command. Edit the name in the status line.
It includes the extension for a file and omits the trailing slash for a
directory. Use **Left**, **Right**, **Home**, **End**, **Backspace** and
**Delete** to edit, or **Ctrl+u** to clear everything before the cursor.
Press **Enter** to rename or **Esc** to cancel. An unchanged name does nothing.
If a name is rejected, edit it in the prompt and try again or press **Esc**.

Use one name in the same directory. The same name restrictions as creation
apply, with no trailing slash. Existing destinations are reserved. Close any
Helix buffers at or below the source or destination first, including inactive
buffers and new files that have never been saved. Links and deleted rows
cannot be renamed.

Renaming keeps the entry selected after sorting, preserves expanded branches
and reveals hidden names. Files inside a renamed directory keep their contents.
References to the old path in code or symbolic links are unchanged.

Use **Space** then **m** to move an entry. Enter an existing directory
relative to the visible root, such as `src/lib`, or `.` for the root. The
entry keeps its name. The plugin rejects moves into the source subtree,
existing destinations and moves between different devices. Avoid concurrent
changes during rename or move. A delete and a create in a sketch always
request two independent actions.

## Git status

In a Git worktree, `:tree` displays staged and unstaged changes and untracked
files. The marker and the entire label share a color. Outside Git the tree
uses its plain layout. A failed status request leaves previous colors visible
until the worker obtains fresh status.

| Marker | Meaning | Theme scope |
| --- | --- | --- |
| `+` | New or untracked | `diff.plus.tree` |
| `M` | Modified, conflicted or mixed directory | `diff.delta.tree` |
| `~` | Rename destination reported by Git | `diff.delta.tree` |
| `-` | Deleted | `diff.minus.tree` |

Directories summarize descendant changes. A live directory with deleted
children shows **M**. Missing tracked paths appear in red until Git clears
the deletion. You can expand missing directories to browse deleted paths.
Git omits empty untracked directories and removals of untracked files.
An unstaged move may appear as a deletion and a new file.

The markers are searchable scratch text. Actions use literal paths from the
row model. Status is asynchronous. A worktree may be browsable before its
first colors arrive.

## Automatic refresh

The watcher and visible-directory timestamp checks run on a 250 ms timer.
Checks rotate through up to 32 cached directories per tick. A changed
directory invalidates its listing. Press **r** to force a full refresh.
Opening files and returning via **Ctrl+o** preserves the tree session.

During a sketch or review, external changes are queued. They cannot add
deletions to your plan. Changes to reviewed targets may block application.
The Git worker coalesces requests and checks periodically while focused for
changes such as staging or switching branches.

## Architecture

See the [architecture decisions](ARCHITECTURE.md) for the design and tradeoffs.

- [tree.scm](../tree.scm) coordinates scratch identity, focus, expansion,
  bounded listing reuse, watcher callbacks and background jobs. A branch
  toggle splices the affected rows and repaints the scratch.
- [tree/model.scm](../tree/model.scm) sorts and escapes listings, projects
  visible rows and tracks editable slots and explicit deletion targets.
- [tree/fs.scm](../tree/fs.scm) discovers worktrees, checks literal paths,
  prepares review manifests, applies operations and reports partial failures.
- [tree/git.scm](../tree/git.scm) parses NUL-delimited porcelain v1,
  tracks direct status and aggregates directory markers. The worker requests
  child detail for expanded untracked directories in bounded batches.

## Nix integration

With [helix-plugins-nix](https://codeberg.org/maxschipper/helix-plugins-nix) and
its Home Manager module enabled, use an attribute set for
`programs.helix.plugins`. The key `tree` matches the package name in `cog.scm`.
The module copies the Scheme files under `$XDG_DATA_HOME/steel/cogs/tree` and
preserves their relative paths.

To use this checkout, add the following to your Home Manager configuration.
Replace the path with your checkout and use impure evaluation for a path outside
the consumer flake. Keep any other plugins in the same attribute set.

```nix
programs.helix.plugins = {
  tree = /absolute/path/to/tree.hx;
  inherit (pkgs.helixPlugins) helix-file-watcher;
};
```

For highlighting, use the local package in the module's `let` block and
pass it to Home Manager. The package includes the query and excludes tests.

```nix
tree = pkgs.callPackage /absolute/path/to/tree.hx/package.nix {
  inherit (pkgs.helixPlugins) buildHelixPlugin;
};
```

In the Home Manager module, use the active theme name in place of
`truecolors-dark` if needed.

```nix
programs.helix.plugins.tree = tree;
xdg.configFile."helix/runtime/queries/tree-hx".source = "${tree}/runtime/queries/tree-hx";
programs.helix.themes.truecolors-dark = {
  "diff.plus.tree" = "#50d880";
  "diff.delta.tree" = "#ffcf4d";
  "diff.minus.tree" = "#ff6262";
};
```

For a pinned installation, replace the `tree` assignment with a fetcher. This
example pins v0.1.0, which predates entry creation and automatic refresh.

```nix
tree = pkgs.fetchFromGitHub {
  owner = "thatwhichisdev";
  repo = "tree.hx";
  rev = "8943ca8748ce68e58a032b705d09a2f3e1bf9836";
  hash = "sha256-C+OZcL+dlXxYfP8sP3LgZqPqbx9IX4BEYXw1bSciwd8=";
};
```

For a published release, replace `rev` with `tag = "vX.Y.Z";` using an existing
tag. Set `hash = pkgs.lib.fakeHash;`, build once and copy the reported actual
hash. Update both the pin and hash for each release. The standalone
`package.nix` filters out the test modules.

If migrating from the reference configuration's `tree-hx` flake input, remove
the old `treeHx` import and input, run `nix flake lock` in the consumer and
check that only that input disappeared.

## Run the tests

From the checkout, run `bash tests/run.sh` with Steel, Git and coreutils on PATH. The
runner creates a temporary cog directory and filesystem fixtures, then runs all
feature tests in one Steel process. Each `tests/test-*.scm` module exports a
test function called by `tests/run.scm`. Shared assertions and fixtures live in
`tests/test-support.scm`.

The suite exercises the tree model and filesystem operations directly. Steel CLI
0.8.2 skips the empty-file creation check because it lacks `#:exists 'error`.
The check runs automatically on Steel builds that support exclusive creation.
File naming and collision checks run on both versions.

## Limits and troubleshooting

- **Unknown command** — Check `hx --version`, the Steel-enabled build,
  `init.scm`, the cog link and `:log-open`. Restart after replacing the cog.
- **Modified marker** — The pinned bindings expose neither a read-only scratch
  setter nor a clean-revision reset. Rendering marks the tree dirty. Opening a
  file keeps the tree alive for `Ctrl+o`. Helix may warn about unsaved changes
  on exit. Return to the tree and press `q` to close it. Outside a draft, the
  next tree action discards transient edits and cancels that action. Repeat the
  key to continue.
- **Key handling** — Steelix handles repeat-insert before local keymaps. A
  transparent Helix event filter handles plain `.` and `d` in the focused tree.
  It also reads the confirmation during a draft. Other bindings use
  a document ID. A post-command hook retires the scratch before configuration or
  workspace trust reloads invalidate Steel state. Close the tree before an
  external config reload.
- **Unavailable paths** — Fix permissions or refresh with `r`. Links (including
  broken links and cycles) show `@` and special files show `[special]`. Both are
  leaves. Control characters are escaped for display. Steel skips names it
  cannot represent as UTF-8. Paths below the editor root are checked again
  before expansion or opening. Checks and the editor's subsequent open are
  separate operations, so concurrent filesystem replacement cannot be excluded.
  Large expanded directories are read synchronously.
