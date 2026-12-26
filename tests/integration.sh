#!/usr/bin/env bash
# Evaluate the direct-install migration in a disposable copy of the reference flake.
set -euo pipefail
plugin=$(realpath "$(dirname "$0")/..")
ref=$(realpath "${1:-$HOME/.config/nix-config}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R "$ref"/{flake.nix,flake.lock,hosts,modules,secrets} "$tmp/"
cd "$tmp"
# Exercise the README example verbatim, including the raw source attribute.
sed -n '/^plugins = {$/,/^};$/p' "$plugin/README.md" > plugins.nix
test -s plugins.nix
sed -i '/^    tree-hx = {$/,/^    };$/d' flake.nix
sed -i '
  /^  treeHx = import /,/^  };$/d
  /^  tree = pkgs.fetchFromGitHub {/I,/^  };$/d
  /^        plugins = /,/^        []}];$/ {
    /^        plugins = /r plugins.nix
    d
  }
' modules/helix.nix
sed -i 's|"oil/oil.scm"|"tree/tree.scm"|;s|(o ":oil")|(o ":tree")|' modules/init.scm
case "${2:-local}" in
  local)
    mkdir tree-source
    cp -R "$plugin"/{cog.scm,tree.scm,tree,tests} tree-source/
    sed -i '/^  tree = pkgs.fetchFromGitHub {/,/^  };/c\  tree = ../tree-source;' modules/helix.nix
    ;;
  github) ;;
  *) echo "Expected local or github" >&2; exit 1 ;;
esac
nix flake lock --offline "path:$tmp"
python3 - "$ref/flake.lock" <<'PY'
import json, sys
old = json.load(open(sys.argv[1]))
new = json.load(open("flake.lock"))
key = old["nodes"]["root"]["inputs"].pop("tree-hx", None)
if key:
    del old["nodes"][key]
assert old == new, "unrelated lock changes"
PY
nix eval --offline --impure --json --expr '
  let
    host = (builtins.getFlake ("path:" + toString ./.)).nixosConfigurations.viva;
    hm = host.config.home-manager.users.thatwhichisapple;
    link = hm.xdg.dataFile."steel/cogs/tree".source;
  in assert builtins.all (a: a.assertion) hm.assertions;
     assert link.cogName == "tree";
     {
       system = host.pkgs.stdenv.hostPlatform.system;
       editor = hm.programs.helix.package.outPath;
       plugins = builtins.attrNames hm.programs.helix.plugins;
       tree = toString link;
       drv = link.drvPath;
       dependencies = builtins.listToAttrs (map (name: {
         inherit name;
         value = toString hm.xdg.dataFile."steel/${name}".source;
       }) [ "cogs/notify" "cogs/helix-file-watcher" "cogs/xit" "cogs/yank-flash" "native" ]);
       init = builtins.readFile hm.xdg.configFile."helix/init.scm".source;
     }' > result.json
nix build --no-link "$(python3 -c 'import json; print(json.load(open("result.json"))["drv"])')^*"
cat result.json
