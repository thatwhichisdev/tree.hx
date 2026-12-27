#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export STEEL_HOME="$tmp/steel"
mkdir -p "$STEEL_HOME/cogs" "$tmp/fixture/paths/dir"
ln -s "$repo" "$STEEL_HOME/cogs/tree"
ln -s "$repo/tests" "$STEEL_HOME/cogs/tests"

cd "$tmp/fixture"
touch paths/dir/leaf "paths/"$'-α :q!\nfile'
ln -s nowhere paths/broken
ln -s . paths/cycle
ln -s dir paths/link
mkdir delete-links
ln -s ../paths/dir delete-links/outside
mkfifo paths/pipe
steel "$repo/tests/run.scm"
