# pkgs/imessage-exporter/default.nix: reads an iOS backup's sms.db and writes
# conversations as HTML/TXT. Upstream ships no Linux binary.
{ lib, rustPlatform, fetchFromGitHub, sqlite }:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "imessage-exporter";
  version = "5.0.1";

  src = fetchFromGitHub {
    owner = "ReagentX";
    repo = "imessage-exporter";
    tag = finalAttrs.version;
    hash = "sha256-gB4KskAlwHFtzhqPCK6gXbPrxubqn++xn4JvGit5dCA=";
  };

  cargoHash = "sha256-LhZi8LjmAcsmcRJZkoYD64A7/guN9NU9iSYO/uwFfsk=";
  cargoBuildFlags = [ "-p" "imessage-exporter" ];
  buildInputs = [ sqlite ];
  # tests read fixture databases from macOS paths
  doCheck = false;

  meta = {
    description = "Export iMessage conversations from an iOS backup";
    homepage = "https://github.com/ReagentX/imessage-exporter";
    license = lib.licenses.gpl3Plus;
    mainProgram = "imessage-exporter";
  };
})
