{
  description = "Base major mode for Emacs tables of row objects";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      # One nixpkgs closure: the formatter shares our package set.
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The house Emacs package build, ERT run, lint gate and formatter.
    common.url = "github:nagy/common";
  };

  outputs =
    inputs@{
      flake-parts,
      treefmt-nix,
      common,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        treefmt-nix.flakeModule
        common.flakeModules.treefmt
        common.flakeModules.emacs
      ];

      # Elisp is arch-independent, so one system covers every consumer.
      systems = [ "x86_64-linux" ];

      perSystem =
        { pkgs, ... }:
        {
          # Version, description, licence, homepage and maintainers come from
          # the header of list-mode.el.  The ERT suite runs inside the package
          # build, and the package is also `checks.list-mode', which is what
          # `nix flake check' gates.
          nagy.emacs = {
            enable = true;
            src = ./.;
            name = "list-mode";

            # list-mode-evil.el requires evil to byte-compile and the evil
            # suite needs it to run, but the installed package must not
            # depend on it: only the optional layer does.
            buildRequires = [ pkgs.emacsPackages.evil ];
          };
        };
    };
}
