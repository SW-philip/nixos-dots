# M5Stack Cardputer ADV (roro9stack with the drmis patch): repaint it when it is plugged in.
# The script and the theme-change consumer are home/cardputer.
{
  # By serial (its MAC): every ESP32-S3 board shares 303a:1001.
  services.udev.extraRules = ''
    SUBSYSTEM=="tty", ACTION=="add", ATTRS{idVendor}=="303a", ATTRS{serial}=="B8:1F:3F:6E:9C:60", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}+="drmis-cardputer.service"
  '';
}
