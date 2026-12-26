#!/usr/bin/env bash
set -euo pipefail
out=$(realpath "$1")
tests=$(realpath "$(dirname "$0")")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" STEEL_HOME="$tmp/steel"
mkdir -p "$STEEL_HOME/cogs" "$tmp/fixture/dir"
ln -s "$out" "$STEEL_HOME/cogs/tree"
cd "$tmp/fixture"
touch -- dir/leaf $'-α :q!\nfile'
ln -s nowhere broken
ln -s . cycle
ln -s dir link
mkfifo pipe
steel "$tests/model.steel"
