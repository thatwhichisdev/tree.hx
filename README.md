# tree.hx

A searchable file tree for Helix with Steel.

## Preview

<!-- Add the preview image here. -->

## Overview

Run `:tree` to browse the working directory in a `*tree*` buffer. Expand folders
as you go, search visible names with `/` and press Enter to open a file.

In a Git worktree, use `o` or `O` to add entries and `xd` to remove them.
Review the batch with `:w` and press `y` to apply. Rename with `Space+r` or move
with `Space+m`. Outside Git, the tree opens as a read-only explorer.

See the [plugin reference](docs/README.md) for installation, key bindings,
batch editing, architecture and troubleshooting.

# Licensing

tree.hx is released under the [MIT License](LICENSE).
