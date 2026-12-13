# pkgs/proton-drive-cli/default.nix: Proton's official Drive CLI, a Bun-compiled
# binary. rclone's protondrive backend is rejected by Proton (422/2028), so this
# is the photo library's way onto Proton Drive.
# Hash is the sha256 of the binary Proton lists with a SHA-512 on
# proton.me/download/drive/cli (checked against it when bumping).
{ lib, stdenvNoCC, fetchurl, autoPatchelfHook, glib, libsecret }:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "proton-drive-cli";
  version = "0.9.0";

  src = fetchurl {
    url = "https://proton.me/download/drive/cli/${finalAttrs.version}/linux-x64/proton-drive";
    hash = "sha256-T2b5hLY2EITUZWe49P1IUfQnHrn3fl0YHh7/PIozJQE=";
  };

  dontUnpack = true;
  # stripping drops the appended Bun payload
  dontStrip = true;
  nativeBuildInputs = [ autoPatchelfHook ];
  # Bun dlopens glib + libsecret by soname to keep the session in the keyring
  runtimeDependencies = [ (lib.getLib glib) libsecret ];

  installPhase = ''
    install -Dm755 $src $out/bin/proton-drive
  '';

  meta = {
    description = "Proton Drive command-line client";
    homepage = "https://proton.me/download/drive/cli/index.html";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "proton-drive";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
