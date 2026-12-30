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

            # The detail buffer folds its sections through magit-section,
            # which the Package-Requires header names, and timestamp values
            # need ts, which the header names too.
            packageRequires = [
              pkgs.emacsPackages.magit-section
              pkgs.emacsPackages.ts
            ];

            # list-mode-evil.el requires evil to byte-compile, and its suite
            # needs it to run, but the installed package must not depend on
            # it: only the optional layer does.  ts repeats here because the
            # dev shell wrapper descends only into buildRequires packages.
            buildRequires = [
              pkgs.emacsPackages.evil
              pkgs.emacsPackages.ts
            ];

            # package-lint reads an online ELPA, which holds no entry for a
            # dependency that the build installs from the store, so stub the
            # entry that it queries after package-initialize.  The stub takes
            # its version from the header, or the gate would report the version
            # of the stub rather than the version that the package names.
            lint.extraEval = [
              ''
                (advice-add 'package-initialize :after
                            (lambda ()
                              (require 'lisp-mnt)
                              (let* ((header
                                      (with-temp-buffer
                                        (insert-file-contents "list-mode.el")
                                        (lm-header "package-requires")))
                                     (version
                                      (version-to-list
                                       (cadr (assq 'magit-section
                                                   (read header))))))
                                (setq package-archive-contents
                                      (cons (cons 'magit-section
                                                  (list (package-desc-create
                                                         :name 'magit-section
                                                         :version version
                                                         :summary "Sections"
                                                         :kind 'tar)))
                                            package-archive-contents)))))
              ''
            ];
          };
        };
    };
}
