{
  config,
  options,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.hardware.gravity;

  # Cross package set, mirroring hardware.asahi so an x86_64 installer can
  # prebuild the aarch64 kernel and bootloader.
  pkgs' =
    if cfg.pkgsSystem != "aarch64-linux" then
      import (pkgs.path) {
        crossSystem.system = "aarch64-linux";
        localSystem.system = cfg.pkgsSystem;
        overlays = [ cfg.overlay ];
      }
    else
      pkgs;

  kernel = config.boot.kernelPackages.kernel;
  initrd = "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}";

  bootM1n1 = cfg.m1n1Package;

  # Apple SoCs that Gravity's stack targets, per selected machine class.
  allowedSocs =
    if cfg.m4 then
      [
        "t6020"
        "t6021"
        "t6022"
      ]
    else if cfg.neo then
      [
        "t8140"
        "t8142"
      ]
    else
      [ ];
  socClass = if cfg.m4 then "M4-class (M4, M4 Pro, M4 Max)" else "MacBook Neo (A18 Pro)";
  socPattern = lib.concatMapStringsSep "|" (s: "*apple,${s}*") allowedSocs;

  # m1n1 loads a concatenated payload chain: FDTs, initramfs, then the
  # (uncompressed, therefore last) kernel image. Configuration statements
  # appended after the payloads are interpreted by m1n1's kboot.
  bootArgs = lib.concatStringsSep " " (
    config.boot.kernelParams ++ lib.optional (cfg.bootArgs != "") cfg.bootArgs
  );

  bootBin = pkgs.runCommand "gravity-boot.bin" { } ''
    test -f ${kernel}/Image || { echo "missing ${kernel}/Image" >&2; exit 1; }
    test -f ${initrd} || { echo "missing initrd at ${initrd}" >&2; exit 1; }

    cat ${bootM1n1}/lib/m1n1/m1n1.bin \
        ${kernel}/dtbs/apple/*.dtb \
        ${initrd} \
        ${kernel}/Image \
        > $out
    ${lib.optionalString (bootArgs != "") ''
      printf 'chosen.bootargs=%s\n' ${lib.escapeShellArg bootArgs} >> $out
    ''}
  '';

  firmwareService = {
    description = "Extract Gravity Linux vendor firmware from the EFI system partition";

    before = [
      "systemd-udevd.service"
      "systemd-udev-trigger.service"
      "sysinit.target"
      "shutdown.target"
    ];
    conflicts = [ "shutdown.target" ];
    wantedBy = [ "sysinit.target" ];

    unitConfig.DefaultDependencies = false;

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      mkdir -p /lib/firmware
      ln -sfn /vendorfw /lib/firmware/vendor

      if [ -e /vendorfw ]; then
        echo ":: Gravity: Vendor firmware was loaded by the bootloader"
        exit 0
      fi

      if [ ! -e /proc/device-tree/chosen/gravity,efi-system-partition ]; then
        echo ":: Gravity: Missing gravity,efi-system-partition variable, firmware will not be loaded!"
        exit 0
      fi

      echo ":: Gravity: Triggering early load of NVMe modules..."
      modprobe nvme-apple

      for i in $(seq 0 50); do
        [ -e /sys/bus/platform/drivers/nvme-apple/*.nvme/nvme/nvme*/nvme*n1/ ] && break
        sleep 0.1
      done

      if [ ! -e /sys/bus/platform/drivers/nvme-apple/*.nvme/nvme/nvme*/nvme*n1/ ]; then
        echo ":: Gravity: Timed out waiting for NVMe device" >&2
        exit 1
      fi

      mkdir -p /run/.system-efi
      esp_uuid="$(tr -d '\0' < /proc/device-tree/chosen/gravity,efi-system-partition)"
      mount "PARTUUID=$esp_uuid" /run/.system-efi

      if [ ! -e /run/.system-efi/vendorfw ]; then
        echo ":: Gravity: Vendor firmware not found in ESP." >&2
        umount /run/.system-efi
        exit 1
      fi

      mkdir -p /vendorfw
      if [ -f /run/.system-efi/vendorfw/firmware.cpio ]; then
        ( cd /; cpio --quiet -i < /run/.system-efi/vendorfw/firmware.cpio )
      else
        cp -a /run/.system-efi/vendorfw/. /vendorfw/
      fi
      echo ":: Gravity firmware unpacked successfully"
      umount /run/.system-efi
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !config.hardware.asahi.enable;
        message = ''
          hardware.gravity.enable and hardware.asahi.enable are mutually exclusive:
          Gravity replaces the Asahi kernel/boot chain with its M4-capable fork.
        '';
      }
      {
        assertion = !(cfg.m4 && cfg.neo);
        message = ''
          hardware.gravity.m4 and hardware.gravity.neo are mutually exclusive:
          M4 (t6020/t6021/t6022) and MacBook Neo (t8140/t8142) are separate SoC classes.
        '';
      }
    ];

    nixpkgs.overlays = lib.mkMerge [
      (lib.mkIf (cfg.overlay != null) (lib.mkBefore [ cfg.overlay ]))
      # The Gravity AGX UMD must match the kernel's KMD; override Mesa unless
      # the user prefers to wire it up themselves.
      (lib.mkIf cfg.useGravityMesa [
        (final: prev: {
          mesa = prev.mesa-gravity;
        })
      ])
    ];

    hardware.gravity.pkgs = pkgs';

    boot.kernelPackages = lib.mkForce pkgs'.linux-gravity;

    # m1n1's payload loader understands gzip and xz, not zstd.
    boot.initrd.compressor = lib.mkDefault "gzip";

    boot.kernelParams = [
      "earlycon"
      "console=tty0"
      "boot.shell_on_fail"
      "nvme_apple.flush_interval=0"
    ];

    boot.initrd.availableKernelModules = [
      "apple-mailbox"
      "apple_nvmem_spmi"
      "nvme_apple"
      "pinctrl-apple-gpio"
      "macsmc"
      "macsmc-power"
      "macsmc-input"
      "macsmc-hwmon"
      "macsmc-reboot"
      "i2c-pasemi-platform"
      "tps6598x"
      "sn201202x"
      "apple-dart"
      "apple-sart"
      "dwc3"
      "dwc3-of-simple"
      "xhci-pci"
      "pcie-apple"
      "gpio_macsmc"
      "phy-apple-atc"
      "nvmem_apple_efuses"
      "spi-apple"
      "spi-hid-apple"
      "spi-hid-apple-of"
      "rtc-macsmc"
      "spmi-apple-controller"
      "apple-dockchannel"
      "dockchannel-hid"
      "apple-rtkit-helper"

      # USB boot (installer) and recovery shells
      "usb-storage"
      "xhci-plat-hcd"
      "usbhid"
      "hid_generic"

      "thunderbolt_apple"
      "reset_apple_cio"
    ];

    boot.loader.efi.canTouchEfiVariables = lib.mkForce false;

    boot.loader.grub = lib.mkMerge [
      (lib.mkDefault {
        efiSupport = true;
        efiInstallAsRemovable = true;
        device = "nodev";
      })
      {
        extraFiles = {
          "m1n1/boot.bin" = bootBin;
        };
      }
    ];

    boot.initrd.systemd = lib.mkMerge [
      (lib.mkIf (cfg.m4 || cfg.neo) {
        services.gravity-soc-check = {
          description = "Verify the Apple SoC matches the selected Gravity machine class";
          before = [
            "sysinit.target"
            "shutdown.target"
          ];
          conflicts = [ "shutdown.target" ];
          wantedBy = [ "sysinit.target" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            compatible="$(tr -d '\0' < /proc/device-tree/compatible)"
            case "$compatible" in
              ${socPattern}) ;;
              *)
                echo ":: Gravity: unsupported SoC ($compatible)." >&2
                echo ":: Gravity: hardware.gravity expects ${socClass} (${lib.concatStringsSep ", " allowedSocs})." >&2
                echo ":: Gravity: use hardware.asahi for other Apple Silicon machines." >&2
                exit 1
                ;;
            esac
          '';
        };
      })
      (lib.mkIf cfg.extractPeripheralFirmware {
        extraBin.cpio = lib.getExe pkgs.cpio;
        mounts = [
          {
            what = "vendorfw";
            where = "/sysroot/lib/firmware/vendor";
            type = "tmpfs";
            options = "mode=0755";
            wantedBy = [ "initrd-fs.target" ];
          }
        ];
        services.gravity-peripheral-firmware = firmwareService;
        services.gravity-peripheral-firmware-install = {
          description = "Install Gravity vendor firmware to the root filesystem";
          wantedBy = [ "initrd.target" ];
          before = [ "initrd.target" ];
          unitConfig = {
            ConditionPathExists = "/vendorfw";
            RequiresMountsFor = "/sysroot/lib/firmware/vendor";
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/bin/cp -a /vendorfw/. /sysroot/lib/firmware/vendor";
          };
        };
      })
    ];

    # Stage1 (installed into macOS with kmutil) chainloads m1n1/boot.bin from
    # the ESP; keep it in sync with each generation. Installing boot.bin as the
    # boot object itself also boots (it is a complete m1n1 payload).
    boot.loader.systemd-boot.extraFiles = {
      "m1n1/boot.bin" = bootBin;
    };
    boot.loader.limine.additionalFiles = {
      "m1n1/boot.bin" = bootBin;
    };

    system.build.gravityBoot = bootBin;

    # 900 outranks mkDefault but not an explicit user setting.
    hardware.sensor.iio.enable = lib.mkOverride 900 true;
  };

  options.hardware.gravity = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable Gravity Linux components for M4-class Apple Silicon Macs:
        the GravityLinux/linux kernel, Gravity's m1n1 fork, and a direct
        m1n1 payload boot chain instead of Asahi's U-Boot.
      '';
    };

    pkgsSystem = lib.mkOption {
      type = lib.types.str;
      default = "aarch64-linux";
      description = ''
        System architecture used to build the Gravity kernel and bootloader.
      '';
    };

    pkgs = lib.mkOption {
      type = lib.types.raw;
      description = ''
        Package set used to build the Gravity packages. Defaults to the ambient
        set, or a cross set when pkgsSystem is not aarch64-linux.
      '';
    };

    overlay = lib.mkOption {
      type = lib.types.nullOr (
        lib.mkOptionType {
          name = "nixpkgs-overlay";
          description = "nixpkgs overlay";
          check = lib.isFunction;
          merge = lib.mergeOneOption;
        }
      );
      default = import ../../packages/overlay.nix;
      defaultText = "overlay provided with the module";
      description = "The nixpkgs overlay for the Gravity packages.";
    };

    m1n1Package = lib.mkOption {
      type = lib.types.package;
      default = cfg.pkgs.m1n1-gravity;
      defaultText = lib.literalExpression "config.hardware.gravity.pkgs.m1n1-gravity";
      description = "m1n1 package used for the Gravity boot payload.";
    };

    useGravityMesa = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Replace nixpkgs' Mesa with Gravity's fork, which carries the M4-family
        AGX UMD. Disable if you manage the graphics stack yourself.
      '';
    };

    m4 = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Target M4, M4 Pro and M4 Max SoCs (t6020/t6021/t6022). The initrd check
        refuses other SoCs with a pointer to hardware.asahi. Mutually exclusive
        with `hardware.gravity.neo`. Setting both to false skips the check.
      '';
    };

    neo = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Target the MacBook Neo (A18 Pro, t8140/t8142) instead of M4-class
        machines. Mutually exclusive with `hardware.gravity.m4`.
      '';
    };
    bootArgs = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Extra kernel command line written as `chosen.bootargs` into the m1n1
        payload. This replaces the device tree's default bootargs, so leave it
        empty unless you need to override them.
      '';
    };

    extractPeripheralFirmware = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Mount the EFI system partition in the initrd using Gravity's
        `gravity,efi-system-partition` device-tree variable and copy the
        installer-provided `vendorfw` firmware into the root filesystem.
      '';
    };
  };
}
