#!/usr/bin/env bash
# Evaluate the reference host in a disposable, non-Git flake.
set -euo pipefail
plugin=$(realpath "$(dirname "$0")/..")
ref=$(realpath "${1:-$HOME/.config/nix-config}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R "$ref"/{flake.nix,flake.lock,hosts,modules,secrets} "$tmp/"
cd "$tmp"
sed -i "/^  inputs = {/a\    tree-hx = { url = \"path:$plugin\"; flake = false; };" flake.nix
sed -i '
  /^let$/a\  treeHx = import "${inputs.tree-hx}/package.nix" {\n    inherit (pkgs.helixPlugins) buildHelixPlugin;\n  };
  s/^          oil-hx$/          treeHx/
' modules/helix.nix
sed -i 's|"oil/oil.scm"|"tree/tree.scm"|;s|(o ":oil")|(o ":tree")|' modules/init.scm
nix flake lock --offline "path:$tmp"
python3 - "$ref/flake.lock" <<'PY'
import json, sys
old = json.load(open(sys.argv[1]))
new = json.load(open("flake.lock"))
del new["nodes"][new["nodes"]["root"]["inputs"].pop("tree-hx")]
assert old == new, "unrelated lock changes"
PY
nix eval --offline --impure --json --expr '
  let
    host = (builtins.getFlake (toString ./.)).nixosConfigurations.viva;
    hm = host.config.home-manager.users.thatwhichisapple;
    plugins = hm.programs.helix.plugins;
    link = hm.xdg.dataFile."steel/cogs/tree".source;
  in assert builtins.all (a: a.assertion) hm.assertions;
     assert (builtins.head plugins).outPath == toString link;
     {
       system = host.pkgs.stdenv.hostPlatform.system;
       editor = hm.programs.helix.package.outPath;
       cogs = map (p: p.cogName) plugins;
       tree = toString link;
       dependencies = builtins.listToAttrs (map (name: {
         inherit name;
         value = toString hm.xdg.dataFile."steel/${name}".source;
       }) [ "cogs/notify" "cogs/helix-file-watcher" "cogs/xit" "cogs/yank-flash" "native" ]);
       init = builtins.readFile hm.xdg.configFile."helix/init.scm".source;
     }'
