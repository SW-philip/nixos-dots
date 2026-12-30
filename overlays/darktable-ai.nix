# darktable's AI tools (object mask, neural restore) are off by default in nixpkgs. The
# models are fetched at runtime from darktable's preferences > AI.
# drop when: nixpkgs builds darktable withAi by default.
{ ... }:
_final: prev: {
  darktable = prev.darktable.override { withAi = true; };
}
