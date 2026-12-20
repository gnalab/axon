{
  description = "The cluster's hosts, built with axon";

  inputs = {
    axon.url = "github:gnalab/axon";
    # `--inputs-from .` (the justfile, the installer) takes the framework's nixpkgs
    nixpkgs.follows = "axon/nixpkgs";
  };

  outputs =
    { axon, self, ... }:
    axon.lib.mkCluster {
      inherit self;
      # a path, not self: self's string context would put the whole repo into every system
      root = ./.;
    };
}
