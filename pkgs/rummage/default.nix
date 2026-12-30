# Rummage: an app-store page for browsing nixpkgs. home/rummage.nix installs it.
# data/ is a snapshot, refreshed by build.py: its sources change daily, so a fetch can't be pinned.
{ runCommand, xz }:
runCommand "rummage" { nativeBuildInputs = [ xz ]; } ''
  mkdir $out
  cp ${./index.html} $out/index.html
  for f in apps tools; do xz -dc ${./data}/$f.js.xz > $out/$f.js; done
''
