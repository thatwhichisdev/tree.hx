# tree.hx reference

In tree.hx 0.2.0-dev, `:tree` opens the Helix working directory in a searchable
`*tree*` scratch document. The root is implicit. You see its children first,
then the contents of each directory you expand. Browsing leaves the working
directory and files untouched. You can create or delete one entry at a time.
Use external tools for renaming, moving and Git operations.

[Installation](#installation) · [Usage](#usage) · [Create one
entry](#create-one-entry) · [Delete one entry](#delete-one-entry) ·
[Git status](#git-status) · [Automatic refresh](#automatic-refresh) ·
[Architecture](#architecture) · [Tests](#run-the-tests) ·
[Troubleshooting](#limits-and-troubleshooting)

## Installation

Tested on `nixosConfigurations.viva` (`aarch64-linux`) with the reference
`nixos-unstable` lock, Steelix `6be323a8` (embedded Steel `b4c8eb61`) and
helix-plugins-nix `31001111`. Check that your Helix build includes Steel.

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
  | o / O                   | Start one new entry below / above the cursor in insert mode                       |
  | x then d                | Remove one whole row and wait for `:w` to delete it from disk                     |
  | q                       | Cancel a draft, otherwise close the tree and return to the previous live document |

After opening a file, press **Ctrl+o** to jump back to the selected row. Helix
keeps its native jump history, so later jumps may take more than one press to
unwind. Use **q** in the tree to close it explicitly.

Use native movement, selections and `/`, `n`, `N`. Search sees only rendered
rows. Actions use the primary cursor. After a refresh, a missing entry falls
back to its nearest visible ancestor or a nearby entry. Directories sort first,
then other entries. Each group uses case-sensitive lexical order. Expansion is
remembered by absolute path until you change roots or reload the configuration.

## Delete one entry

1. Move to a regular file or directory. Press **x** to select the whole line,
   then **d** to remove it from the buffer. Check the path in the status line.
2. Press **q** to cancel, or type **:w** and press **Enter** to delete the
   entry permanently. The prompt also accepts `:write`, `:w!` and `:write!`.

**Deleting a directory recursively removes everything inside it**, including
hidden and collapsed entries. Links inside it are removed without following
their targets. There is no trash or undo after saving. Partial lines, multiple
selections, placeholders, links, special files and already deleted rows cannot
be selected for deletion. Further edits prevent saving.

Deleted rows return with a red `-` using the `diff.minus.tree` theme scope.
Expand a deleted directory to browse its former children. The tree remembers
deletions even outside Git until you close it or change roots. After reopening,
only deletions still reported by Git appear.

## Git status

In a Git worktree, `:tree` displays staged and unstaged changes and untracked
files. The marker and the entire label share a color. Outside Git, or when
Git status is unavailable, the tree uses its plain layout.

| Marker | Meaning | Theme scope |
| --- | --- | --- |
| `+` | New or untracked | `diff.plus.tree` |
| `M` | Modified, conflicted or mixed directory | `diff.delta.tree` |
| `~` | Rename destination reported by Git | `diff.delta.tree` |
| `-` | Deleted | `diff.minus.tree` |

Directories inherit their descendants' markers. A directory with different
changes shows `M`. Expand it to see the individual paths. Deleted paths stay
visible until Git clears the deletion. You can expand a deleted directory
and browse its missing entries. Git omits empty untracked directories.
An unstaged move can appear as a deletion and a new file.

The markers are part of the searchable scratch text. The tree uses the
original paths for navigation and creation. Editing an existing marker
triggers the same validation as editing an existing filename.

## Automatic refresh

Opening `:tree` starts a recursive watch on the Helix working directory. The
separate `spawn-watcher` command is optional and handles reloading open files.

Every 250 ms, tree.hx checks for changes and redraws the visible tree once per
batch. The native watcher reports modifications. Tree.hx also checks directory
timestamps for the root and visible expanded branches to catch creates and
removals. Collapsed directories are read when expanded. Changes while another
buffer has focus are applied when you return to the tree.

**A filesystem refresh discards unfinished edits**, including a new entry and
its confirmation prompt. Start the entry again with **o** or **O**. Press **r**
to force a refresh if the filesystem misses a notification.

While the tree has focus, a worker checks Git status about every two seconds.
A status-only update reuses cached directory listings and waits until a draft
or transient edit is resolved.

## Create one entry

1. Select a file and press **o** for the line below or **O** for the line above.
   The new entry belongs to the selected file's directory.
2. Type a name such as `notes.md` for an empty file or `notes/` for a directory.
3. Press **Esc**, type **:w!** or **:write!**, then press **Enter**. The tree
   refreshes, sorts the entries and selects the new path. Creating a dotfile
   also turns on hidden entries.

On an expanded directory, **o** inserts its first child. **O** inserts a sibling
above it. Both keys create siblings on a collapsed directory. On `(empty)` or
`(hidden entries only)`, either key creates a child there.

While a draft is active, **:** opens a tree-local confirmation prompt. It
accepts only `w!`, `write!` and `q` without arguments. **Esc** dismisses the
prompt. Press **q** in normal mode to discard the draft. If the name is
rejected, correct it in insert mode or cancel. Ordinary buffers keep Helix's
native commands.

The parent is fixed when insertion begins. Changing indentation cannot move the
entry. Use a single name. Empty or whitespace-only names, `.`, `..`, embedded
slashes, control characters, multiple lines and edits to other rows are
rejected. Existing names, including hidden and broken links, are reserved. The
exclamation mark never authorizes overwriting. Files use exclusive creation.
Steel's directory creation and parent checks are separate operations, so avoid
concurrent changes to parent directories.

## Architecture

The plugin has four Scheme modules. The editor owns the session and supplies
directory listings to the model. The model returns rows for display and
validated drafts. Only the filesystem module creates or deletes paths.

  | Module                              | Responsibility                                                                                |
  | ---                                 | ---                                                                                           |
  | [tree.scm](../tree.scm)             | Helix commands, document identity, key handling, session state, refresh and watcher callbacks |
  | [tree/model.scm](../tree/model.scm) | Entry and row data, sorting, filtering, expansion, rendering, selection and draft validation  |
  | [tree/fs.scm](../tree/fs.scm)       | Directory iteration, path and type checks, creation and recursive deletion                    |
  | [tree/git.scm](../tree/git.scm)     | NUL-delimited Git status parsing, absolute paths, directory markers and deleted entries        |

### Opening and navigating

`tree` reads the Helix working directory and remembers the document you came
from. It reuses the live, pathless scratch by document ID or creates one with
`hx.new`. The buffer map and event filter use that ID. A new root resets
expansion and replaces the watcher. Closing the tree stops polling and returns
to the previous document if it still exists.

`redraw!` passes a directory reader to `flatten-tree`. Each entry holds a path,
kind and literal name. The model visits expanded directories depth-first and
emits one row per line. Each row carries its path, kind, depth, parent and
display label. Placeholder rows have no path and retain their parent. The reader
caches listings and timestamps only for directories visited in the current
redraw. Collapsing a branch drops its listings. Reopening it reads fresh
contents and restores any remembered descendant expansions.

`render` joins labels with newlines. The editor stores that text as `expected`
and maps the primary cursor's character offset to a row index using the Helix
rope. `dispatch` checks the text before acting on that index. Actions use the
row's original path, so escaped characters and display markers stay out of
filesystem operations. Before expansion or opening, `check-path` walks the
components below the root and checks their types without following symlinks.
Opening a file with `hx.open` records the tree position in Helix's jump list.

### Refresh and selection

`start-watch!` schedules a callback on the editor thread every 250 ms. Each
callback checks that its watcher still owns the session. It drains the event
queue and remembers changes while the tree is unfocused. On focus, a pending
event or changed directory timestamp triggers one `refresh!`, which clears the
cache and redraws. Manual refresh and hidden-entry toggling also clear the
cache.

`restore-index` looks for the selected path, then its nearest visible ancestor,
then the real row closest to the old index. It returns zero when only
placeholders remain. During a draft, refresh uses the original row index because
the editable line has shifted the cursor.

### Creating an entry

1. Native `open_below` or `open_above` enters insert mode. The post-command hook
   checks for exactly one new blank line and verifies the original rows.
2. `start-draft` fixes the parent and records the original index and the exact
   text on either side of the editable name. `draft-entry` checks both
   boundaries and converts the name into a file or directory entry.
3. The tree's event filter reads the confirmation in normal mode. `save-draft!`
   calls `create-entry!`, which checks the canonical root, parent chain and full
   directory listing before creating the entry. On success the editor clears the
   draft and refreshes around the new path.

### Deleting an entry

The focused tree checks the selection against the original row before calling
Helix's `delete_selection`. Saving verifies the entire remaining text and
visible directory timestamps. `delete-entry!` checks the root and path types,
records the subtree by parent path, then calls Steel's file or directory
deletion primitive. Rendering merges live entries, the session's deleted
entries and Git deletions in that order, keeping one row per path.

Scanning and deleting a subtree runs synchronously and can pause the editor
for large directories. Avoid concurrent changes. Checks and deletion are
separate operations and a recursive failure can leave a partially removed tree.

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

From the checkout, run `bash tests/run.sh` with the Steel CLI on PATH. The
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
