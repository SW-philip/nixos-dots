# 2026.10.26 can't solve the n challenge of YouTube's player since 2026-11-23
# ("a.addOnDisposeCallback is not a function", yt-dlp #18123), so every
# download fails with "This video is not available".
# drop when: nixpkgs-unstable ships yt-dlp >= 2026.11.23 (a no-op from then on).
{ ... }:
_final: prev: {
  yt-dlp =
    if prev.lib.versionAtLeast prev.yt-dlp.version "2026.11.23" then
      prev.yt-dlp
    else
      prev.yt-dlp.overridePythonAttrs (_old: rec {
        version = "2026.11.23";
        src = prev.fetchFromGitHub {
          owner = "yt-dlp";
          repo = "yt-dlp";
          tag = version;
          hash = "sha256-BpxnzY9GOs9sTv/ZWAwYiiJS7VfaMtp5HHOtXDAGgc0=";
        };
      });
}
