# bcma + brcmsmac with BCMA_DRIVER_GPIO on, so the wifi card can drive the laptop's wireless
# light. nixpkgs leaves that option off, which silently drops brcmsmac's led.c; building the
# two modules here avoids compiling a whole kernel for one bool.
# The option changes struct bcma_drv_cc, so a stock module that uses bcma (b43) must not be
# loaded next to these.
{ stdenv, lib, kernel, kernelModuleMakeFlags }:

stdenv.mkDerivation {
  pname = "brcmsmac-led";
  inherit (kernel) version;

  inherit (kernel) src;
  nativeBuildInputs = kernel.moduleBuildDependencies;

  unpackPhase = ''
    mkdir build
    tar -xf $src -C build --strip-components=2 --wildcards '*/drivers/bcma/*'
    tar -xf $src -C build --strip-components=5 --wildcards \
      '*/drivers/net/wireless/broadcom/brcm80211/brcmsmac/*' \
      '*/drivers/net/wireless/broadcom/brcm80211/include/*'
    cd build
    # The wireless button resets the card's output-enable bits, which led.c sets only at
    # probe: from then on the light ignored every write. Set the direction each time.
    substituteInPlace brcm80211/brcmsmac/led.c \
      --replace-fail 'gpiod_set_value(' 'gpiod_direction_output('
    cat > Kbuild <<'EOF'
    subdir-ccflags-y += -DCONFIG_BCMA_DRIVER_GPIO=1 -DCONFIG_BRCMSMAC_LEDS=1
    obj-m += bcma/ brcm80211/brcmsmac/
    EOF
  '';

  hardeningDisable = [ "pic" ];

  # modules_install puts them in updates/, which depmod prefers over the stock copies.
  makeFlags = kernelModuleMakeFlags ++ [
    "-C"
    "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    "M=$(PWD)"
    "INSTALL_MOD_PATH=${placeholder "out"}"
    "CONFIG_BCMA_DRIVER_GPIO=y"
    "CONFIG_BRCMSMAC_LEDS=y"
  ];
  buildFlags = [ "modules" ];
  installTargets = [ "modules_install" ];
  enableParallelBuilding = true;

  meta = {
    description = "brcmsmac wifi driver with its radio LED support compiled in";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
