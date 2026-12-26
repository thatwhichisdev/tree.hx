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
      type == "directory" && baseNameOf path == "tree" || builtins.match ".*[.]scm" path != null;
  };
}
