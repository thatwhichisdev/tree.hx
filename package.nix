{ buildHelixPlugin }:
buildHelixPlugin {
  pname = "tree";
  version = "0.1.0";
  # The builder installs every Scheme file recursively, including tests.
  src = builtins.path {
    name = "tree-source";
    path = ./.;
    filter =
      path: type:
      type == "directory" && baseNameOf path == "tree" || builtins.match ".*[.]scm" path != null;
  };
}
