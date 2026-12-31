# touch-cancel.patch: KOReader ignores SDL's FINGER_CANCELED (wl_touch.cancel), which
# Pinnacle sends when it takes a swipe that starts at a screen edge. The finger then counts
# as down until KOReader is restarted, so every later swipe or tap is a two-finger gesture
# and no page turns. Drops all touches instead.
# drop when: grep FINGER_CANCELED in koreader's (koreader-base) ffi/SDL3.lua finds a handler.
_:
_final: prev: {
  koreader = prev.koreader.overrideAttrs (o: {
    postInstall = (o.postInstall or "") + ''
      patch -p1 -d $out/lib/koreader < ${./koreader/touch-cancel.patch}
    '';
  });
}
