# pkgs/snowhush/default.nix: snow (or rain) falling over the desktop and settling
# on it. Upstream's Wayland build, plus pinnacle.patch: a window source fed by
# the Pinnacle config over a socket ($SNOWHUSH_PINNACLE_SOCKET), and SIGUSR1/2
# to stop the fall / clear what lies (home/pinnacle/config/snowhush.lua).
# PolyForm Noncommercial: personal use only.
{ lib, rustPlatform, fetchFromGitHub, fetchurl, makeWrapper, pkg-config, wayland, libglvnd, fontconfig }:

let
  # Depth Anything V2 Small, which upstream's build.rs downloads; same revision and hash it checks.
  weights = fetchurl {
    url = "https://huggingface.co/depth-anything/Depth-Anything-V2-Small/resolve/03876f8651c73a60fe4c2c48294e09fcb6838fcf/depth_anything_v2_vits.pth";
    hash = "sha256-cV+t4Tvo8in4pwzAIGb2VvJCOlnv/QV5GXu/V4YOE3g=";
  };
in
rustPlatform.buildRustPackage {
  pname = "snowhush";
  version = "0.15.0-unstable-2026-12-09";

  src = fetchFromGitHub {
    owner = "mbezruchko";
    repo = "Snowhush";
    rev = "b5f370cea50ee4f66e6eec342992df7744202038";
    hash = "sha256-NGwKhjphEzZlbhKkeqTD9ECoMSp7QOb6KUL0GzT3kY8=";
  };

  # corners.patch: a top-right radius apart from the top-left one, for the leaf corners.
  # opacity.patch: fallingOpacity up to 400, so rain can be drawn stronger.
  patches = [ ./pinnacle.patch ./corners.patch ./opacity.patch ];
  # the workspace's crates sit side by side; the app is linux/
  cargoRoot = "linux";
  buildAndTestSubdir = "linux";
  # Vendored copy (reading ${src}'s would be import-from-derivation); refresh on a bump.
  cargoLock.lockFile = ./Cargo.lock;
  postPatch = ''
    ln -sf ${./Cargo.lock} linux/Cargo.lock
  '';

  SNOWHUSH_DEPTH_WEIGHTS = weights;

  nativeBuildInputs = [ pkg-config makeWrapper ];
  buildInputs = [ wayland libglvnd ];

  # tests want a display and the GPU
  doCheck = false;

  # EGL and GLES are dlopened
  postFixup = ''
    wrapProgram $out/bin/snowhush \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libglvnd wayland ]} \
      --prefix PATH : ${lib.makeBinPath [ fontconfig ]}
  '';

  meta = {
    description = "Snow, leaves or rain falling on the desktop and settling on its windows";
    homepage = "https://github.com/mbezruchko/Snowhush";
    license = lib.licenses.unfree; # PolyForm Noncommercial 1.0.0
    mainProgram = "snowhush";
    platforms = lib.platforms.linux;
  };
}
