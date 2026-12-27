{ buildHelixPlugin }:
buildHelixPlugin {
  pname = "tree";
  version = "0.2.0-dev";
  # The builder installs every Scheme file recursively, including tests.
  src = builtins.path {
    name = "tree-source";
    path = ./.;
    filter =
      path: type:
      type == "directory" && builtins.elem (baseNameOf path) [
        "tree"
        "runtime"
        "queries"
        "tree-hx"
      ] || builtins.match ".*[.]scm" path != null;
  };
}
