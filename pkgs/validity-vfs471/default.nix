# HP's closed driver for the Validity VFS471 swipe reader (138a:003c), which libfprint
# has never supported: the vcsFPService daemon, the library that talks to it, and
# vfs-capture, which takes one swipe and writes the picture (for libfprint-vfs471).
{ lib, stdenv, fetchurl, libarchive, autoPatchelfHook, libusb-compat-0_1, libusb1 }:
stdenv.mkDerivation {
  pname = "validity-vfs471";
  version = "4.5-136.0";
  src = fetchurl {
    url = "https://ftp.hp.com/pub/softpaq/sp84501-85000/sp84530.tar";
    hash = "sha256-3JEo+WVTLdAUDZvPZi73pBgLpf0YLF+AVhGcDpZ8A2Q=";
  };

  nativeBuildInputs = [ libarchive autoPatchelfHook ];
  buildInputs = [ libusb-compat-0_1 libusb1 ];
  # libusb-compat dlopens libusb-1.0
  runtimeDependencies = [ libusb1 ];

  # The library leaves symbols for matchers it was built without, so it can only bind lazily.
  hardeningDisable = [ "bindnow" ];
  dontStrip = true;

  unpackPhase = ''
    runHook preUnpack
    tar xf $src
    bsdtar xf SP84530/*.x86_64.rpm
    runHook postUnpack
  '';

  buildPhase = ''
    runHook preBuild
    # Linked against OpenSSL 0.9.8, but neither file uses a symbol from it.
    for f in usr/bin/vcsFPService usr/lib64/libvfsFprintWrapper.so; do
      patchelf --remove-needed libcrypto.so.0.9.8 --remove-needed libssl.so.0.9.8 --remove-rpath $f
    done
    $CC -O2 -Wall -o vfs-capture ${./vfs-capture.c} -Lusr/lib64 -lvfsFprintWrapper \
      -Wl,--unresolved-symbols=ignore-in-shared-libs -Wl,-z,lazy
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin usr/bin/vcsFPService vfs-capture
    install -Dm755 -t $out/lib usr/lib64/libvfsFprintWrapper.so
    # The daemon reads it from /usr/sbin; the unit binds it there.
    install -Dm644 -t $out/share/validity usr/sbin/HPUsbVFS471.img
    runHook postInstall
  '';

  meta = {
    description = "Validity VFS471 fingerprint reader driver";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "vcsFPService";
  };
}
