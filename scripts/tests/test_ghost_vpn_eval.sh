#!/usr/bin/env bash
# Evaluates desktop with two ghost regions enabled and asserts the unit wiring.
# Needs desktop's nixpkgs closure: run on desktop (or via scripts/offload.sh on surface).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

expr='
let
  flake = builtins.getFlake (toString ./.);
  cfg = (flake.nixosConfigurations.desktop.extendModules { modules = [ ({ lib, ... }: {
    ghost.vpn.regions = lib.mkForce [ "au" "ca" ];
    ghost.vpn.secretsFile = ./secrets/desktop.yaml;
  }) ]; }).config;
  s = cfg.systemd.services;
  bare = (flake.nixosConfigurations.desktop.extendModules { modules = [ ({ lib, ... }: { ghost.vpn.regions = lib.mkForce [ ]; }) ]; }).config;
  bs = bare.systemd.services;
in {
  auPre       = toString s."wg-quick-ghost-au".serviceConfig.ExecStartPre;
  auBefore    = s."wg-quick-ghost-au".before;
  caConflicts = s."wg-quick-ghost-ca".conflicts;
  gateRequiredBy = s.ghost-killswitch-gate.requiredBy;
  routing     = builtins.readFile s.ghost-routing.serviceConfig.ExecStart;
  nscdHosts   = builtins.match ".*enable-cache[ ]+hosts[ ]+no.*" cfg.services.nscd.config != null;
  bareWg      = builtins.filter (n: builtins.match "wg-quick-ghost-.*" n != null) (builtins.attrNames bs);
  bareSecrets = builtins.filter (n: builtins.match "protonvpn_ghost_.*" n != null) (builtins.attrNames bare.sops.secrets);
  bareCore    = builtins.filter (n: bs ? ${n}) [ "ghost-killswitch" "ghost-routing" "ghost-killswitch-gate" ];
  units      = builtins.attrNames (builtins.removeAttrs (builtins.intersectAttrs { "wg-quick-ghost-au" = 1; "wg-quick-ghost-ca" = 1; } s) []);
  auConflicts = s."wg-quick-ghost-au".conflicts;
  auWantedBy  = s."wg-quick-ghost-au".wantedBy;
  caWantedBy  = s."wg-quick-ghost-ca".wantedBy;
  secrets     = builtins.filter (n: builtins.match "protonvpn_ghost_.*" n != null) (builtins.attrNames cfg.sops.secrets);
  ifaces      = builtins.filter (n: builtins.match "ghost-.*" n != null) (builtins.attrNames cfg.networking.wg-quick.interfaces);
}'

out=$(nix eval --impure --json --expr "$expr")
fail=0
assert() {  # assert <name> <jq filter> <expected json>
  got=$(printf '%s' "$out" | nix run nixpkgs#jq -- -c "$2")
  if [ "$got" != "$3" ]; then echo "FAIL $1: got $got, want $3"; fail=1; else echo "ok   $1"; fi
}
assert "both region units exist"     '.units'       '["wg-quick-ghost-au","wg-quick-ghost-ca"]'
assert "au conflicts with ca"        '.auConflicts' '["wg-quick-ghost-ca.service"]'
assert "default region starts with login" '.auWantedBy' '["user@1101.service"]'
assert "other region is not auto-started" '.caWantedBy' '[]'
assert "each region's secret is declared" '.secrets | contains(["protonvpn_ghost_desktop_au_conf","protonvpn_ghost_desktop_ca_conf"])' 'true'
assert "one interface per region"    '.ifaces'      '["ghost-au","ghost-ca"]'
assert "region unit runs the prep script" '.auPre | contains("ghost-vpn-prep")' 'true'
assert "au starts before the session" '.auBefore | index("user@1101.service") != null' 'true'
assert "ca conflicts with au"        '.caConflicts' '["wg-quick-ghost-au.service"]'
assert "gate is required by the session" '.gateRequiredBy' '["user@1101.service"]'
assert "routing script uses 5260"    '(.routing | contains("5260")) and (.routing | contains("5090") | not)' 'true'
assert "routing also matches the routing mark" '.routing | contains("fwmark 0x1102")' 'true'
assert "v6 blackhole belongs to the routing unit" '(.routing | contains("-6 route replace blackhole"))' 'true'
assert "nscd hosts cache is off"     '.nscdHosts' 'true'
assert "no regions: no tunnel units" '.bareWg' '[]'
assert "no regions: core units stay" '.bareCore' '["ghost-killswitch","ghost-routing","ghost-killswitch-gate"]'
exit "$fail"
