# Implement tree.hx v0.1.0

Build and test the first working release of tree.hx in the current project. Follow this brief through implementation, Nix packaging, documentation and verification. A design proposal alone is insufficient. Write code, comments and documentation in English. Report the result to me in Russian.

## Scope and workspace

- Work in the dedicated tree.hx directory. Inspect applicable AGENTS.md files, existing files and Git status first. Preserve existing work. If the current directory is the nix-config repository, stop and tell me to run this task in tree.hx.
- Treat my nix-config checkout as a read-only reference. Look in ~/.config/nix-config or a sibling nix-config. Otherwise use https://github.com/thatwhichisdev/nix-config on master. Inspect flake.nix, flake.lock, modules/helix.nix and modules/init.scm. Respect the actual locked inputs. My primary host is nixos-darwin with nixos-unstable. Detect the actual system and configuration attribute from the flake.
- Do not switch or rebuild my system configuration, change my real Helix settings, install into my user profile, publish, push, stage or commit anything. Provide the integration diff in the README and your final response.
- Keep the implementation small. No filesystem mutations by the plugin in v0.1. No rename, create, move, delete, generic save handler, Git integration, file watcher, project-wide indexing, .gitignore parser, icons requiring special fonts or custom UI framework. Future releases may add editing.

## Verify the API before coding

Use Steel Scheme and the embedded Helix modules available in the locked mattwparas/helix steel-event-system build. Standard Helix may lack Steel. Inspect the resolved sources in the Nix store when possible. Useful references from the initial review are below. Prefer the actual lock if it differs.

- https://github.com/mattwparas/helix/blob/6be323a8a3f018a13a7809bd922bb21bc0dcb297/helix-term/src/commands/engine/steel/mod.rs
- https://github.com/mattwparas/steel/blob/b4c8eb61d75926527ef56a15d61ef09cc7a1bbc2/crates/steel-core/src/primitives/fs.rs
- https://github.com/j03-dev/xit.hx/blob/6510d923de9d96d221728bdd10c9f7973106f585/xit/state.scm
- https://github.com/Ra77a3l3-jar/oil.hx/blob/HEAD/oil.scm

Verify module names, exports, command arguments, document IDs, selection offsets, text replacement, buffer-local keymaps and cleanup against source or a running editor. Treat upstream code as a reference. Implement original code. First prove that the installed cog loads and a minimal command opens and closes a named scratch buffer without touching the source document. Then implement the rest.

## User experience

1. Expose :tree through (require "tree/tree.scm"). Start at the editor working directory. Keep the editor working directory unchanged. Use one named scratch document *tree* in the current view. Reuse it on repeated invocation. Remember the previous non-tree document when entering. Recover if either document was closed. Never replace another document's text.
2. Display an absolute root header followed by indented rows. Use two spaces per depth, a trailing slash for directories, ▸ for collapsed directories and ▾ for expanded directories. Align names at the same depth. Render the root expanded, all child directories initially collapsed, directories before other entries and deterministic lexical order within groups. Show dotfiles by default to match my Helix settings. Show an informative empty state. Header and placeholder rows are inert.
3. Read only the root at startup. List child entries on expansion. Keep expansion state by absolute path. Refresh only visible expanded subtrees on demand. Show symlinks distinctly as leaf entries. Never traverse them, including cyclic or broken links. Report permission errors and vanished paths via the editor without breaking subsequent navigation.
4. Keep an explicit mapping from rendered row to entry with its absolute path, kind and depth. Never derive paths by trimming or parsing displayed names. Escape control characters for display so each entry occupies exactly one line. Preserve original path values for operations. Handle spaces, Unicode, leading dashes and punctuation literally. Open regular files with the editor's path API and verify that special characters cannot turn into commands. Do not open devices or FIFOs as regular files.
5. Keep the selected entry on refresh or toggle when possible. If it disappears, choose a visible ancestor or the nearest valid row. Use the primary cursor for actions. Leave native Helix movement, selections, /, n and N intact. Search covers rendered rows only.
6. Bind the following normal-mode keys only inside *tree*. Do not install a global shortcut from the plugin.

| Key | Action |
| --- | --- |
| Enter | Toggle a directory or open a regular file in the same view |
| Tab | Toggle the selected directory |
| h | Collapse an expanded directory, otherwise select its parent |
| l | Expand a collapsed directory, otherwise select its first child if present |
| . | Toggle hidden entries |
| r | Refresh while preserving expansion and selection where possible |
| q | Return to the previous live document or safely close only the tree |

If Helix requires exported helper commands, prefix them with tree- and guard each by document identity. Ensure reloading or reopening does not accumulate hooks or duplicate buffers.

## Safety and implementation

Use a normal Helix document so native search works. Prefer a read-only document if supported. If user edits are possible, treat them as transient. Detect stale text before dispatching actions, restore the rendered model and cancel that action. An edited row must never open the wrong file. Avoid unsaved-change prompts caused by rendering where the API allows. Never force-close a user document or globally override :w, :q or editor settings. Explain any unavoidable API limits.

Use Steel filesystem primitives. No subprocesses, shell commands, Python, external tree utilities, native extensions, custom grammars, extra Steel packages or runtime installers. Build and test tooling may use Nix and local test utilities. Separate pure row generation and navigation from editor effects so tests can run without Helix. Prefer a few cohesive modules over layers of wrappers.

## Packaging and integration

Use cog.scm, tree.scm, optional internal modules under tree/, package.nix, README.md and tests as needed. Use the following cog metadata.

```scheme
(define package-name 'tree)
(define version "0.1.0")
(define dependencies '())
```

Reuse the helix-plugins-nix builder already present in my config. Inspect its actual install phase and verify the installed path. Start with this package.nix, adjusting to the locked builder if necessary.

```nix
{ buildHelixPlugin }:
buildHelixPlugin {
  pname = "tree";
  version = "0.1.0";
  src = ./.;
}
```

Keep the consumer simple. No extra overlay or standalone flake required. Document the following end-to-end integration with final tested names.

1. In the existing inputs block of nix-config/flake.nix add

```nix
tree-hx = {
  url = "github:thatwhichisdev/tree.hx";
  flake = false;
};
```

2. In the existing let block of modules/helix.nix add

```nix
treeHx = import "${inputs.tree-hx}/package.nix" {
  inherit (pkgs.helixPlugins) buildHelixPlugin;
};
```

3. Replace only oil-hx with treeHx in programs.helix.plugins. Keep the Steelix package, Home Manager module, overlay, Xit, watcher and yank-flash untouched.
4. In modules/init.scm replace (require "oil/oil.scm") with (require "tree/tree.scm") and replace (o ":oil") with (o ":tree") inside the existing Space map. Leave Space x and all other initialization intact.
5. Include a local development route using a temporary copy of nix-config and an absolute path:/.../tree.hx input. Verify before publishing. Document the switch to the GitHub input after publication and how to update only tree-hx in the lock file. Never require a live GitHub repository for local tests.

## Verification and acceptance

- Run deterministic tests for sorting, flattening, expand/collapse, hidden filtering, parent selection, empty and missing entries, cursor restoration, inert rows, special names and stale row detection. Use temporary fixtures for symlinks and filesystem cases. Check lazy loading with an instrumented reader or equivalent.
- Build the package using the locked overlay from nix-config. For example, use nix build --impure --no-link --print-out-paths --expr with builtins.getFlake on an absolute path to the reference config, import its nixpkgs for builtins.currentSystem with its helix-plugins overlay and import the local package.nix using that builder. Inspect the output for the correct cog name, entry point and internal modules. Test the installed artifacts rather than accidentally loading the source tree.
- In a disposable config copy, apply the documented diff with the local path input, evaluate the matching host or the relevant Home Manager configuration and verify plugin resolution. Avoid unrelated input updates. No system activation.
- Smoke-test the locked Steelix in a temporary HOME and isolated XDG/Steel paths with a real terminal or PTY. Launch outside the plugin source. Check :tree, nested traversal, / followed by n and N, hidden toggle, refresh after an external fixture change, opening a file with spaces and Unicode, returning with q, repeated opening and closing, and key isolation. Verify an unsaved source document survives. Verify opening a tree and navigating does not modify fixture files. Test Space o with the documented init snippet.
- Run the tests you can actually execute. If blocked, diagnose and retry using available local tooling. Distinguish automated results, interactive checks and unverified behavior. Never claim successful installation from static inspection alone.
- Document exact reproducible build and test commands, keybindings, scope, limitations and troubleshooting in README.md. Summarize changed files, results, remaining limitations, the minimal nix-config diff and a suggested Conventional Commit message. Stop after local implementation and verification.
