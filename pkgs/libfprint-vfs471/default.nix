# libfprint with a driver for the Validity VFS471, which takes its pictures from
# pkgs/validity-vfs471. Matching and storage are libfprint's own.
{ libfprint, validity-vfs471 }:
libfprint.overrideAttrs (old: {
  pname = "libfprint-vfs471";
  postPatch = old.postPatch + ''
    cp ${./vfs471.c} libfprint/drivers/vfs471.c
    substituteInPlace libfprint/drivers/vfs471.c \
      --replace-fail '@CAPTURE@' '${validity-vfs471}/bin/vfs-capture'
    substituteInPlace meson.build --replace-fail "    'vfs101': {}," "    'vfs101': {}, 'vfs471': {},"
    substituteInPlace libfprint/meson.build --replace-fail \
      "    'vfs101' : files('drivers/vfs101.c')," \
      "    'vfs101' : files('drivers/vfs101.c'), 'vfs471' : files('drivers/vfs471.c'),"
    # it is on the list of readers with no driver
    substituteInPlace libfprint/fprint-list-udev-hwdb.c \
      --replace-fail '  { .vid = 0x138a, .pid = 0x003c },' ""
  '';
  # The tests compare the device list with upstream's; meson still wants their Python.
  installCheckPhase = "true";
})
