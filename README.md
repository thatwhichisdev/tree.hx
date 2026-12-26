# tree.hx · v0.1.0

Browse the Helix working directory in a searchable `*tree*` scratch document.
The plugin uses the Steel filesystem and Helix APIs. It reads one directory
at startup and lists branches as you expand them. It leaves the working
directory and files untouched. There is no filesystem editing, Git integration,
ignore-file processing, watcher, index or runtime installer.

Tested on `nixosConfigurations.viva` (`aarch64-linux`) with the reference
`nixos-unstable` lock, Steelix `6be323a8` (embedded Steel `b4c8eb61`) and
helix-plugins-nix `31001111`. A stock Helix build may lack Steel.

## Usage

Load `(require "tree/tree.scm")` in `init.scm` and run `:tree`. Repeating
the command refreshes the existing tree. The plugin adds no global shortcut.
The integration below assigns **Space o**.

```text
▾ /home/me/project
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
| q | Close the tree and return to the previous document if still live |

Use native movement, selections and `/`, `n`, `N`. Search sees only rendered
rows. Actions use the primary cursor. After a refresh, a missing entry falls
back to its nearest visible ancestor or a nearby entry. Headers and messages
have no entry action. Directories sort first, then other entries, each group
in case-sensitive lexical order. Expansion is remembered by absolute path
until you change roots or reload the configuration.

## Nix integration

Apply this diff to the reference configuration **after publication**. For
development, use the local input described below. Keep the existing Steelix
package, overlay, Home Manager module, other plugins and initialization.

```diff
--- a/flake.nix
+++ b/flake.nix
@@ -37,2 +37,6 @@
   inputs = {
+    tree-hx = {
+      url = "github:thatwhichisdev/tree.hx";
+      flake = false;
+    };
     nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
--- a/modules/helix.nix
+++ b/modules/helix.nix
@@ -7,2 +7,5 @@
 let
+  treeHx = import "${inputs.tree-hx}/package.nix" {
+    inherit (pkgs.helixPlugins) buildHelixPlugin;
+  };
   xit = pkgs.helixPlugins.buildHelixPlugin {
@@ -78,3 +81,3 @@
         plugins = with pkgs.helixPlugins; [
-          oil-hx
+          treeHx
           helix-file-watcher
--- a/modules/init.scm
+++ b/modules/init.scm
@@ -1,3 +1,3 @@
 (require "helix/keymaps.scm")
-(require "oil/oil.scm")
+(require "tree/tree.scm")
 (require "xit/xit.scm")
@@ -13,3 +13,3 @@
     (space
-      (o ":oil")
+      (o ":tree")
       (x ":Git"))))
```

The existing builder copies Scheme files with relative paths intact.
`package.nix` filters the source to exclude test scripts. The output is the
cog itself. Home Manager links it at `$XDG_DATA_HOME/steel/cogs/tree`
(usually `~/.local/share/steel/cogs/tree`). The entry point is
`tree/tree.scm` relative to the cogs directory.

## Build and verify locally

Run from this checkout as a regular user. Local tests need no published
tree.hx repository. The offline commands assume the reference flake inputs
and build dependencies are cached. Use the pinned Steelix on PATH, Steel CLI
(tested with 0.8.2), Bash, Python 3 and pyte for the PTY checks.

```bash
out=$(nix build --offline --impure --no-link --print-out-paths \
  --expr '
  let
    f = builtins.getFlake (toString ~/.config/nix-config);
    pkgs = import f.inputs.nixpkgs { system = builtins.currentSystem; overlays = [ f.inputs.helix-plugins.overlays.default ]; };
  in import ./package.nix { inherit (pkgs.helixPlugins) buildHelixPlugin; }')
find "$out" -type f -printf '%P\n' | sort
bash tests/run.sh "$out"

# Obtain a test-only Python environment without changing the user profile.
py=$(nix build --no-link --print-out-paths --impure \
  --expr '
  let p = (builtins.getFlake (toString ~/.config/nix-config)).inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
  in p.python3.withPackages (ps: [ ps.pyte ])')
hx --version
"$py/bin/python3" tests/smoke.py "$out"
```

Expect `cog.scm`, `tree.scm`, `tree/fs.scm` and `tree/model.scm`.
The model tests use an instrumented reader and real temporary files. The PTY
test starts outside the checkout with isolated HOME, XDG directories and
STEEL_HOME. It loads only the installed cog and a Space o binding by default.
It checks screen contents, cursor positions, literal paths, permission errors,
external changes, search, repeated use, transient edits, unsaved source text,
fixture integrity and clean shutdown.

### Test the consumer before publishing

`tests/integration.sh` copies the reference flake, lock, hosts, modules and
encrypted secrets to a temporary directory. It applies the diff with
`url = "path:/absolute/path/to/tree.hx";` derived from this checkout,
locks that copy and compares all other lock nodes with the original. It
evaluates the viva Home Manager assertions, plugins, cog link and init file.
It performs no activation. Rerun it after source edits to refresh the local
input hash.

```bash
hm=$(mktemp)
bash tests/integration.sh "$HOME/.config/nix-config" > "$hm"
cat "$hm"
# Also test the evaluated init with its existing cogs and native watcher.
# The referenced Steelix and dependency outputs must exist locally.
"$py/bin/python3" tests/smoke.py "$out" "$hm"
rm "$hm"
```

After publishing, use the GitHub URL in the diff. From the consumer flake
directory, run `nix flake lock` to add a new input or
`nix flake update tree-hx` to refresh only that input. Check the lock diff.

## Limits and troubleshooting

- **Unknown command** — Check `hx --version`, the Steel-enabled build,
  `init.scm`, the cog link and `:log-open`. Restart after replacing the cog.
- **Modified marker** — The pinned bindings expose neither a read-only
  scratch setter nor a clean-revision reset. Rendering marks the tree dirty.
  Use `q` or open an entry to discard the scratch safely. If you edit it,
  the next tree action restores the model and cancels that action. Repeat
  the key. Native save and quit commands retain their normal behavior.
  Switching away manually can leave the tree open. Return with `:tree`.
- **Key handling** — Steelix handles repeat-insert before local keymaps.
  A transparent Helix event filter consumes plain `.` only in the focused
  tree in normal mode. Other bindings use a document ID. A post-command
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
