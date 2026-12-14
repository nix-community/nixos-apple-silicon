# NixOS on M4-class Apple Silicon and MacBook Neo with Gravity Linux components

This is an **experimental, untested-on-hardware** path, scoped to the machine
classes Gravity supports in its alpha: M4-class Apple Silicon (M4, M4 Pro, M4
Max — SoCs `t6020`/`t6021`/`t6022`) and the MacBook Neo (A18 Pro —
`t8140`/`t8142`). It replaces Asahi's M1/M2 kernel, boot chain and U-Boot with
the components Gravity Linux ships for those machines.

`hardware.gravity.m4` (default `true`) and `hardware.gravity.neo` (default
`false`) select the class and are mutually exclusive. M1/M2/M3 remain on
`hardware.asahi`; the module's initrd SoC check refuses other SoCs unless both
flags are false. Expect alpha-quality behaviour and keep a macOS recovery path
available.

## What this uses

| Component | Source | Nix attribute |
| --- | --- | --- |
| Kernel (Linux 7.3 + M4 drivers, P3S, 16K pages) | `GravityLinux/linux` | `pkgs.linux-gravity` |
| Bootloader/hypervisor (m1n1 fork) | `GravityLinux/bootloader` | `pkgs.m1n1-gravity` |
| Mesa (M4 AGX UMD) | `GravityLinux/mesa` | `pkgs.mesa-gravity` |

The kernel config is Gravity's Fedora fragment
(`apple-silicon-support/packages/linux-gravity/gravity.config`) plus the arm64
export patches their packaging carries. Three adjustments relative to their
file, because Kconfig consumes answers interactively and cannot enable a
built-in driver whose dependency is answered later in the list:

- choice alternatives answered `=n` were dropped (nixpkgs rejects conflicting
  choice answers), and the ZRAM compressor choice is left at nixpkgs' default;
- tristate drivers are built as modules (`=m`) rather than built-in where
  Gravity ships `=y`; the boot-critical ones (`nvme_apple`, `apple-mailbox`,
  `apple-dart`, etc.) are in `boot.initrd.availableKernelModules`;
- `ignoreConfigErrors` is set, so options Fedora can satisfy but a Nixpkgs
  dependency set cannot are warnings rather than build failures.

## Boot chain

m1n1 loads a concatenated payload. This module builds
`m1n1/boot.bin` as:

```
m1n1.bin + <all apple/*.dtb> + initrd + Image
```

and installs it on the ESP through the loader you enable
(`boot.loader.systemd-boot.extraFiles` etc.). The macOS boot object is Gravity's
small stage1, installed once with `kmutil configure-boot`; it chainloads
`m1n1/boot.bin` from the ESP, so each NixOS generation only needs the file
above to be updated. Installing the generated `boot.bin` itself as the macOS
boot object also works because it is a complete m1n1 payload.

`boot.initrd.compressor` is forced to `gzip`: m1n1's payload loader understands
gzip and xz, not zstd.

## Configuration

```nix
{
  imports = [ inputs.nixos-apple-silicon.nixosModules.apple-silicon-support ];

  # Gravity and Asahi are mutually exclusive.
  hardware.asahi.enable = false;
  hardware.gravity.enable = true;

  # Places m1n1/boot.bin on the ESP. It is not used to boot by itself; the
  # Gravity stage1 does the booting.
  boot.loader.systemd-boot.enable = true;

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/…";
    fsType = "ext4";
  };
}
```

Useful options:

- `hardware.gravity.useGravityMesa` (default `true`): replace nixpkgs' Mesa with
  `mesa-gravity` so the UMD matches the kernel's AGX KMD.
- `hardware.gravity.extractPeripheralFirmware` (default `true`): mount the ESP in
  the initrd via `gravity,efi-system-partition` and copy the installer-provided
  `vendorfw` firmware/calibration into the root filesystem.
- `hardware.gravity.bootArgs`: extra kernel arguments appended after
  `boot.kernelParams`; the combined string is written as `chosen.bootargs` and
  replaces the device tree's default bootargs.
- `hardware.gravity.pkgsSystem`: set to your build machine (e.g.
  `"x86_64-linux"`) to cross-build the kernel/bootloader from an x86_64
  installer.

## Installation outline

There is no NixOS installer support for this path yet. The sequence that follows
is the Gravity tether-boot flow adapted for a NixOS root, and is **not** tested:

1. On macOS, shrink the APFS container and add a container for the Linux root
   (Gravity's docs call this "create a new macOS container"; the NixOS
   `uefi-standalone` guide covers the ESP/USB side).
2. Build the system, then take `system.build.gravityBoot` (the `boot.bin`
   payload) and the ESP contents to the target.
3. In 1TR, lower boot security for the new volume (`bputil -nkas`) and install
   the boot object:
   `kmutil configure-boot -c boot.bin --raw --entry-point 2048 --lowest-virtual-address 0 -v /Volumes/…`.
4. Boot. A serial console (`earlycon`) or the built-in display should show m1n1
   and then the kernel. Re-run step 3 with a new `boot.bin` to change
   generations, or place it at `m1n1/boot.bin` on the ESP and keep the stage1
   boot object installed.

Peripheral firmware (`vendorfw`) is extracted from this machine's macOS
kernelcache. Gravity's installer does that on macOS; a NixOS-side extractor is
not packaged yet, so copy the `vendorfw` directory the installer creates onto
the ESP.

## Known gaps

- No boot menu or generation rollback: stage1 boots one fixed payload.
- No NixOS ISO/installer integration; partitioning and firmware extraction are
  manual.
- Audio still needs Gravity's `beatdropd` and per-board calibration; not
  packaged here.
- Thunderbolt tunneling, fingerprint and some radios are incomplete in
  Gravity's alpha.
- Upstream `nixos-apple-silicon` tracks Asahi and will not take this path; it
  lives in this fork as an opt-in module.
