{ mesa, fetchFromGitHub }:

# Gravity's Mesa fork carries the UMD for the M4-family AGX GPU (including the
# Vulkan 1.4/D3D12 work). It is a full Mesa tree pinned to the release Gravity
# ships, so reuse nixpkgs' Mesa build and only swap the source.
mesa.overrideAttrs (old: {
  version = "26.3.0-devel-110-gravity";

  src = fetchFromGitHub {
    owner = "GravityLinux";
    repo = "mesa";
    rev = "f66f380c648551249df5ba8538983279ca800985";
    hash = "sha256-2T/Bdwzbmu0Y7nuguZ6JoRKvdBhvlxFLz7YYj6TELjg=";
  };
})
