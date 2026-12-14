{
  lib,
  callPackage,
  linuxPackagesFor,
  _kernelPatches ? [ ],
}@args:

let
  extraArgs = lib.removeAttrs args [
    "lib"
    "callPackage"
    "linuxPackagesFor"
    "_kernelPatches"
  ];

  # Linux 7.3 with the Gravity Linux Apple Silicon (M4-class) patch set.
  # Config fragment and arm64 export patches are taken from GravityLinux/packages
  # (kernel/) at the 2026-12-13 release, which is the packaging Gravity ships.
  linux-gravity-pkg =
    {
      stdenv,
      lib,
      fetchFromGitHub,
      buildLinux,
      ...
    }:
    buildLinux (
      lib.recursiveUpdate rec {
        inherit stdenv lib;

        pname = "linux-gravity";
        version = "7.3.0";
        modDirVersion = version;
        extraMeta.branch = "7.3";

        src = fetchFromGitHub {
          owner = "GravityLinux";
          repo = "linux";
          rev = "1ebf7621b8b1de5fe4494f13ef849e18679cbf36";
          hash = "sha256-Iygyl4Z2jLlWoSUt0J6WM/ceDx14nWtpSY3WofU5SqA=";
        };

        kernelPatches = [
          {
            name = "gravity-arm64-export-can-set-direct-map";
            patch = ./0003-arm64-export-can-set-direct-map.patch;
          }
          {
            name = "gravity-arm64-export-set-direct-map-invalid";
            patch = ./0004-arm64-export-set-direct-map-invalid.patch;
          }
          {
            name = "gravity-arm64-export-set-direct-map-default";
            patch = ./0005-arm64-export-set-direct-map-default.patch;
          }
          {
            name = "gravity-arm64-export-dcache-clean-inval-poc";
            patch = ./0006-arm64-export-dcache-clean-inval-poc.patch;
          }
          {
            name = "Gravity Linux config";
            patch = null;
            structuredExtraConfig = with lib.kernel; {
              # Apple Silicon needs a 16K kernel page size. Gravity's config
              # enables P3S (ARM64_PER_PROCESS_PAGE_SIZE) on top of it.
              ARM64_16K_PAGES = yes;
              ARM64_4K_PAGES = no;
              ARM64_64K_PAGES = no;
            };
            features.rust = true;
          }
        ]
        ++ _kernelPatches;

        # Gravity's Fedora config fragment: GPU/DCP, NVMe, audio, USB-C,
        # platform and radio drivers, plus the P3S page-table choices.
        # nixpkgs expects "<OPTION> <value>" answers, not ".config" syntax.
        extraConfig = builtins.replaceStrings [ "CONFIG_" "=" ] [ "" " " ] (
          builtins.readFile ./gravity.config
        );

        # Some options in Gravity's Fedora configuration are unavailable outside
        # Fedora's exact dependency set (or are auto-selected by Kconfig). Keep
        # going with the options that Kconfig can satisfy instead of failing.
        ignoreConfigErrors = true;
      } extraArgs
    );

  linux-gravity = callPackage linux-gravity-pkg { };
in
lib.recurseIntoAttrs (linuxPackagesFor linux-gravity)
