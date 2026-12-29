# EasyEffects crashed several times a day on desktop ("double free or corruption" in
# ~NodeInfo): PipeWire's thread edits the node list while the GUI thread copies it, unlocked.
# The patch puts a mutex on the list.
# drop when: src/pw_model_nodes.hpp upstream guards `list` (not in 8.3.3).
_:
_final: prev: {
  easyeffects = prev.easyeffects.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./easyeffects-list-lock.patch ];
  });
}
