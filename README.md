# tree.hx · 0.2.0-dev

Browse the Helix working directory in a searchable `*tree*` scratch document.
The plugin uses the Steel filesystem and Helix APIs. It reads one directory
at startup and lists branches as you expand them. Browsing leaves the
working directory and files untouched. This development version adds
explicit creation of one empty file or directory at a time and automatic
refresh on filesystem changes. There is no rename, move, delete, Git
integration or project index.

Tested on `nixosConfigurations.viva` (`aarch64-linux`) with the reference
`nixos-unstable` lock, Steelix `6be323a8` (embedded Steel `b4c8eb61`) and
helix-plugins-nix `31001111`. A stock Helix build may lack Steel.

## Usage

Load `(require "tree/tree.scm")` in `init.scm` and run `:tree`. Repeating
the command refreshes the existing tree. The plugin adds no global shortcut.
The integration below assigns **Space o**.

```text
▾ src/
  ▸ tests/
    main.rs
  .env
  latest @
  README.md
```

| Normal mode in the tree | Action |
| --- | --- |
| Enter | Toggle a directory or open a regular file in this view |
| Tab | Toggle a directory |
| h | Collapse an open directory, otherwise select its parent if visible |
| l | Expand a directory or select its first visible child |
| . | Toggle dotfiles and hidden directories, initially shown |
| r | Reread visible expanded directories and restore selection |
| o / O | Start one new entry below / above the cursor in insert mode |
| q | Cancel a draft, otherwise close the tree and return to the previous live document |

After opening a file, press **Ctrl+o** to jump back to the selected row.
Helix keeps its native jump history, so later jumps may take more than one
press to unwind. Use **q** in the tree to close it explicitly.

Use native movement, selections and `/`, `n`, `N`. Search sees only rendered
rows. Actions use the primary cursor. After a refresh, a missing entry falls
back to its nearest visible ancestor or a nearby entry. Directories sort first,
then other entries. Each group uses case-sensitive lexical order.
Expansion is remembered by absolute path
until you change roots or reload the configuration.

## Automatic refresh

Install [helix-file-watcher](https://github.com/mattwparas/helix-file-watcher)
alongside tree.hx, including its native library. Forge declares this dependency
through `cog.scm`. The Nix example below includes it explicitly. Opening
`:tree` starts a recursive watch on the Helix working directory. The separate
`spawn-watcher` command is optional and handles reloading open files.

Every 250 ms, tree.hx checks for changes and redraws the visible tree once
per batch. The native watcher reports modifications. Tree.hx also checks
directory timestamps for the root and visible expanded branches to catch
creates and removals. Collapsed directories are read when expanded.
Changes while another buffer has focus are applied when you return to the tree.

**An automatic refresh discards unfinished edits**, including a new entry
and its confirmation prompt. Start the entry again with **o** or **O**.
Press **r** to force a refresh if the filesystem misses a notification.

## Create one entry

1. Select a file and press **o** for the line below or **O** for the line
   above. The new entry belongs to the selected file's directory.
2. Type a name such as `notes.md` for an empty file or `notes/` for a directory.
3. Press **Esc**, type **:w!** or **:write!**, then press **Enter**.
   The tree refreshes, sorts the entries and selects the new path. Creating
   a dotfile also turns on hidden entries.

On an expanded directory, **o** inserts its first child. **O** inserts a
sibling above it. Both keys create siblings on a collapsed directory.
On `(empty)` or `(hidden entries only)`, either key creates a child there.

While a draft is active, **:** opens a tree-local confirmation prompt.
It accepts only `w!`, `write!` and `q` without arguments. **Esc** dismisses
the prompt. Press **q** in normal mode to discard the draft. If the name
is rejected, correct it in insert mode or cancel. Ordinary buffers keep
Helix's native commands.

The parent is fixed when insertion begins. Changing indentation cannot
move the entry. Use a single name. Empty or whitespace-only names, `.`,
`..`, embedded slashes, control characters, multiple lines and edits to
other rows are rejected. Existing names, including hidden and broken
links, are reserved. The exclamation mark never authorizes overwriting.
Files use exclusive creation. Steel's directory creation and parent checks
are separate operations, so avoid concurrent changes to parent directories.

## Nix integration

With [helix-plugins-nix](https://codeberg.org/maxschipper/helix-plugins-nix)
and its Home Manager module enabled, use an attribute set for
`programs.helix.plugins`. The key `tree` matches the package name in
`cog.scm`. The module copies the Scheme files under
`$XDG_DATA_HOME/steel/cogs/tree` and preserves their relative paths.

In the reference `modules/helix.nix`, keep the existing Xit derivation and
replace the plugin list with this block. The pin installs the published
v0.1.0 snapshot, which predates entry creation and automatic refresh. Use the local path below
to try the development version.

```nix
plugins = {
  tree = pkgs.fetchFromGitHub {
    owner = "thatwhichisdev";
    repo = "tree.hx";
    rev = "8943ca8748ce68e58a032b705d09a2f3e1bf9836";
    hash = "sha256-C+OZcL+dlXxYfP8sP3LgZqPqbx9IX4BEYXw1bSciwd8=";
  };
  inherit (pkgs.helixPlugins) helix-file-watcher yank-flash-hx;
  inherit xit;
};
```

Remove the old `treeHx` import and `tree-hx` flake input, then run
`nix flake lock` in the consumer and check that only that input disappeared.
Load `(require "tree/tree.scm")` at the top level of `modules/init.scm`.
Keep `(o ":tree")` in the existing Space map if you want the shortcut.

For local development replace the entire `tree = pkgs.fetchFromGitHub { … };`
assignment with `tree = /absolute/path/to/tree.hx;` and use impure evaluation
for a path outside the consumer flake. For a published release, replace
`rev` with `tag = "vX.Y.Z";` using an existing tag. Set `hash = pkgs.lib.fakeHash;`,
build once and copy the reported actual hash. Update both the pin and hash
for each release. The standalone `package.nix` filters out the test modules.

## Run the tests

From the checkout, run `bash tests/run.sh` with the Steel CLI on PATH.
The runner creates a temporary cog directory and filesystem fixtures, then
runs all feature tests in one Steel process. Each `tests/test-*.scm` module
exports a test function called by `tests/run.scm`. Shared assertions and
fixtures live in `tests/test-support.scm`.

The suite exercises the tree model and filesystem operations directly.
Steel CLI 0.8.2 skips the empty-file creation check because it lacks
`#:exists 'error`. The check runs automatically on Steel builds that support
exclusive creation. File naming and collision checks run on both versions.


## Limits and troubleshooting

- **Unknown command** — Check `hx --version`, the Steel-enabled build,
  `init.scm`, the cog link and `:log-open`. Restart after replacing the cog.
- **Modified marker** — The pinned bindings expose neither a read-only
  scratch setter nor a clean-revision reset. Rendering marks the tree dirty.
  Opening a file keeps the tree alive for `Ctrl+o`. Helix may warn about
  unsaved changes on exit. Return to the tree and press `q` to close it.
  Outside a draft, the next tree action discards transient edits and
  cancels that action. Repeat the key to continue.
- **Key handling** — Steelix handles repeat-insert before local keymaps.
  A transparent Helix event filter consumes plain `.` only in the focused
  tree in normal mode. It also reads the confirmation during a draft.
  Other bindings use a document ID. A post-command
  hook retires the scratch before configuration or workspace trust reloads
  invalidate Steel state. Close the tree before an external config reload.
- **Unavailable paths** — Fix permissions or refresh with `r`. Links
  (including broken links and cycles) show `@` and special files show
  `[special]`. Both are leaves. Control characters are escaped for display.
  Steel skips names it cannot represent as UTF-8. Paths below the editor
  root are checked again before expansion or opening. Checks and the
  editor's subsequent open are separate operations, so concurrent filesystem
  replacement cannot be excluded. Large expanded directories are read
  synchronously.
