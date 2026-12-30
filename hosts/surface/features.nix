{ config, lib, pkgs, ... }:
{
  # ── Force linux-surface kernel (hard invariant) ──
  boot.kernelPackages = lib.mkForce (pkgs.callPackage ../../pkgs/linux-surface { });
}
