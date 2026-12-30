# grade:standalone
# What grep can't see: which repo files really define an option on a host, after mkIf/mkForce.
# scripts/grade.sh runs it on each nixosConfiguration. `words` is every identifier in the repo's
# .nix files: an option path using any other name can't be ours, and must not be touched, because
# some defaults of unused nixpkgs services abort evaluation in a way tryEval can't catch.
{ root, words }: host:
let
  inherit (host) config options pkgs;
  inherit (pkgs) lib;

  known = lib.genAttrs words (_: true);
  ours = d: lib.hasPrefix "${root}/" (toString d.file);
  rel = d: lib.removePrefix "${root}/" (toString d.file);
  try = fallback: v: let r = builtins.tryEval v; in if r.success then r.value else fallback;

  # Only types where a second definition can't add anything; lists, attrsets and lines merge.
  scalar = t: lib.elem (t.name or "") [
    "bool" "str" "singleLineStr" "nonEmptyStr" "path" "package" "enum" "int" "float"
    "unsignedInt" "positiveInt" "unsignedInt16" "signedInt"
  ] || (lib.elem (t.name or "") [ "nullOr" "unique" ] && scalar (t.nestedTypes.elemType or { }));

  dupOption = o: try [ ] (
    # modules/ files are self-contained on purpose, so each may ask for what it needs.
    let files = lib.filter (f: !lib.hasPrefix "modules/" f) (map rel (lib.filter ours o.definitionsWithLocations));
    in lib.optional (scalar o.type && lib.length files > 1) (builtins.deepSeq files {
      option = lib.showOption o.loc;
      inherit files;
    }));

  walk = v: try [ ] (
    if lib.isOption v then dupOption v
    else if lib.isAttrs v then lib.concatMap (n: walk v.${n}) (lib.filter (n: known ? ${n}) (lib.attrNames v))
    else [ ]);

  # nvidia's defaults dereference a driver package that is null without the GPU.
  visible = options // {
    hardware = if config.hardware.nvidia.enabled or false then options.hardware else removeAttrs options.hardware [ "nvidia" ];
  };

  key = p: try null (p.outPath or null);
  name = p: try "?" (lib.getName p);
  repeated = ps:
    lib.mapAttrsToList (_: g: name (lib.head g)) (lib.filterAttrs (k: g: k != "null" && lib.length g > 1)
      (lib.groupBy (p: let k = key p; in if k == null then "null" else builtins.unsafeDiscardStringContext k) ps));

  systemPkgs = lib.concatMap (d: map (p: { inherit p; file = rel d; }) d.value)
    (lib.filter ours options.environment.systemPackages.definitionsWithLocations);
in
{
  options = walk visible;
  packages = repeated (map (x: x.p) systemPkgs);
}
