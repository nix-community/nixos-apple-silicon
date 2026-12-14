{
  lib,
  stdenv,
  buildPackages,
  fetchFromGitHub,
  ...
}:

let
  # m1n1's Rust code targets bare-metal AArch64 without an FPU.
  targetPlatform = lib.systems.elaborate {
    config = "${stdenv.hostPlatform.parsed.cpu.name}-none-elf";
    rust.rustcTarget = "${stdenv.hostPlatform.parsed.cpu.name}-unknown-none-softfloat";
  };
  rust = buildPackages.rust.override {
    stdenv = buildPackages.stdenv.override { inherit targetPlatform; };
  };
  rustPackages = rust.packages.stable.overrideScope (
    f: p: {
      rustc-unwrapped = p.rustc-unwrapped.override {
        stdenv = p.rustc-unwrapped.stdenv.override { inherit targetPlatform; };
      };
    }
  );
  rustPlatform = buildPackages.makeRustPlatform rustPackages;
in
stdenv.mkDerivation (finalAttrs: {
  pname = "m1n1-gravity";
  version = "1.6.1";

  # Gravity's m1n1 fork: M4 stage1/stage2 bring-up, hypervisor and SPTM
  # emulation. Upstream m1n1 is 2.x, so this cannot reuse nixpkgs' package.
  src = fetchFromGitHub {
    owner = "GravityLinux";
    repo = "bootloader";
    rev = "6621a230c7fc786adbcd28579d8bc8b18933eb9f";
    hash = "sha256-sKE08oueyjAQ7Ne4YJcO4rfB9cjujQ9n7B37Ogt5PRk=";
  };

  # m1n1 stage1's FAT support needs an unreleased rust-fatfs. Gravity vendors
  # it; do the same and declare its bitflags/log dependencies (as their RPM
  # spec does) so Cargo never resolves the git source offline.
  fatfsSrc = fetchFromGitHub {
    owner = "rafalh";
    repo = "rust-fatfs";
    rev = "4eccb50d011146fbed20e133d33b22f3c27292e7";
    hash = "sha256-tcchdtuIIN8fkLy/qf9hazkPGT2kdYuPUtC/C1bRfIQ=";
  };

  cargoDeps = rustPlatform.importCargoLock {
    lockFile = ./Cargo.lock;
  };
  cargoRoot = "rust";

  postPatch = ''
        mkdir -p rust/vendor/rust-fatfs
        cp -r ${finalAttrs.fatfsSrc}/. rust/vendor/rust-fatfs/

        # Keep the in-tree lock in sync with the vendored (non-git) fatfs entry so
        # cargoSetupHook's vendored-lock check passes.
        cp ${./Cargo.lock} rust/Cargo.lock

        substituteInPlace rust/Cargo.toml \
          --replace-fail \
            'fatfs = { git = "https://github.com/rafalh/rust-fatfs", rev = "4eccb50d011146fbed20e133d33b22f3c27292e7", default-features = false, features = ["lfn", "alloc"], optional = true }' \
            'fatfs = { path = "vendor/rust-fatfs", default-features = false, features = ["lfn", "alloc"], optional = true }' \
          --replace-fail \
            'uuid = {  version = "1.23", default-features = false, optional = true }' \
            'uuid = {  version = "1.23", default-features = false, optional = true }
    # bitflags and log are dependencies for the vendored fatfs
    bitflags = { version = "2", default-features = false, optional = true }
    log = { version = "0.4", default-features = false, optional = true }' \
          --replace-fail \
            'chainload = ["dep:fatfs", "dep:uuid"]' \
            'chainload = ["dep:bitflags", "dep:log", "dep:fatfs", "dep:uuid"]'
  '';

  nativeBuildInputs = [
    rustPackages.rustc
    rustPackages.cargo
    rustPlatform.cargoSetupHook
  ];

  makeFlags = [
    "ARCH=${stdenv.cc.targetPrefix}"
    "RELEASE=1"
    "CHAINLOADING=1"
  ];

  enableParallelBuilding = true;

  doCheck = false;

  installPhase = ''
    runHook preInstall

    install -Dm644 build/m1n1.bin -t $out/lib/m1n1/
    install -Dm644 3rdparty_licenses/LICENSE.* -t $out/share/doc/m1n1/licenses/
    install -Dm644 LICENSE.GPL2 LICENSE.MIT -t $out/share/doc/m1n1/licenses/

    runHook postInstall
  '';

  meta = {
    description = "Gravity Linux's m1n1 fork (Apple Silicon M4 bootloader/hypervisor)";
    homepage = "https://github.com/GravityLinux/bootloader";
    license = with lib.licenses; [
      gpl2Plus
      gpl2Only
      mit
    ];
    platforms = [ "aarch64-linux" ];
  };
})
