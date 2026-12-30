# Local patches to Pinnacle, built from upstream main (the `pinnacle` flake
# input, pinned in flake.lock) with upstream's own nix/packages/default.nix
# instead of nixpkgs' 0.2.4. Each patch has its own drop condition.
#
# pr422-touch.patch: pinnacle-comp/pinnacle#422 as of its head
# (c3b519c8), unmerged: focus-on-touch, Snowcap touch input and the touch_area
# widget, touch move/resize in the Lua and Rust APIs. Applied first; the
# patches below are rebased onto it.
# drop when: #422 is merged and the flake input moves past it.
#
# touch-rotation.patch: Pinnacle maps touch and pen onto the output's
# logical rectangle without its transform, so on a rotated screen they land
# elsewhere. Applies niri's mapping. Server only.
# drop when: upstream transforms absolute device coordinates.
#
# virtual-pointer.patch: Pinnacle has no wlr-virtual-pointer, which
# niri-bridge needs to inject the Surface's pointer on the desktop. Ports niri's
# implementation and maps absolute motion onto the pointer's bound output
# (Pinnacle otherwise maps every absolute event onto its first output).
# drop when: pinnacle advertises zwlr_virtual_pointer_manager_v1 upstream.
#
# snowcap-output.patch: Snowcap layers have no output field, so the
# compositor puts each one on the focused output; the rails need one per
# monitor. Adds NewLayerRequest.output_name (server and Lua client; the Rust
# client leaves it unset).
# drop when: snowcap's NewLayerRequest has an output field upstream.
#
# window-corners.patch: Pinnacle draws every window as a rectangle; the
# house leaf (24/6/24/6) needs per-corner rounding. Ports niri's clipped-surface
# shader and adds WindowHandle:set_corner_radius (server, proto, Lua client).
# Fullscreen windows stay square; screencasts of a single window are unclipped.
# drop when: pinnacle can round window corners upstream.
#
# layer-popups.patch: Pinnacle re-positions a reactive xdg_popup when
# its parent toplevel commits but not when the parent is a layer surface, so a
# resized GTK popover on sqlch-gui's layer-shell windows is never reconfigured
# and lingers as a ghost until the layer surface dies.
# drop when: upstream updates reactive popups on layer-surface commits.
#
# snap-groups.patch: floating windows in a snap group snap to each
# other's edges and to the output while dragged, and a docked stack moves
# together (WindowHandle:set_snap_group). Applied after window-corners.patch:
# it shares the window proto, Lua client and window state with it.
# drop when: pinnacle has snap groups upstream.
#
# snowcap-stack.patch: Snowcap can't layer widgets; the weather card
# draws rain and snow over its text (WidgetDef.stack, server and Lua client).
# drop when: snowcap has a stack widget upstream.
#
# gestures.patch: Pinnacle forwards touchpad swipes and touches to
# clients and has no way to bind them. Adds Input.swipebind and Input.edgebind
# as ordinary binds (layers, descriptions, bind list) and Input.set_touch_gestures
# (long press, two-finger scroll, tap-then-drag; off by default), plus touchpad
# Input.pinchbind and Input.holdbind, across server, proto, Lua and Rust clients.
# Overlaps upstream PR 417 (touchpad gestures), whose Lua side is unfinished.
# drop when: pinnacle handles touch gestures upstream.
#
# touch-cursor-follow.patch: gestures.patch warps the pointer to the first finger on
# touch-down but never again, so dragging leaves the arrow (and the pointer an
# X11 game sees) at the touch-down point. Warps it on that finger's motion too.
# Applies after gestures.patch.
# drop when: upstream moves the pointer with touch.
#
# osk-protocols.patch: Pinnacle advertises no virtual-keyboard,
# input-method or text-input, so squeekboard can neither type nor tell when a
# text field has focus. Registers Smithay's three.
# drop when: pinnacle advertises zwp_input_method_manager_v2 upstream.
#
# snowcap-layer-configure.patch: Snowcap flushes only when its event loop is
# about to sleep, so a layer created and redrawn (a view request, a message) in
# the same pass reaches the compositor as create, commit and attach at once. A
# buffer before the first configure is a protocol error: the connection dies,
# Snowcap panics and takes Pinnacle down. Holds the draw until configured, as
# popups already do. Server only. Upstream: pinnacle-comp/pinnacle#472.
# drop when: SnowcapLayer::draw_if_scheduled checks initial_configure upstream.
#
# output-resize-maximized.patch: an output's scale, transform or mode change
# re-lays out tiled windows and moves floating ones, but maximized and fullscreen
# windows keep their old size until a tag switch remaps them (the Surface's
# tablet scale and rotation left Firefox cut off). Re-runs their geometry.
# Server only.
# drop when: change_output_state updates maximized/fullscreen windows upstream.
#
# snowcap-motion.patch: Snowcap has no animation, so a config that wants motion
# sends a new view per frame. Adds an `animate` widget (turn and fade into place,
# drawn on the output's frames) and MouseArea.move_shapes (on_move only when the
# pointer goes from one polygon to another), both for Horizn. Also stops Snowcap
# making a new swapchain on every update, and lets a failed present recover.
# Redraws once the GPU renderer has loaded a picture on its thread; without that a
# still layer (the wallpaper) stays blank until something else redraws it.
# Applies after snowcap-stack.patch and pr422-touch.patch.
# drop when: snowcap can animate widgets upstream.
#
# snowcap-gpu-lost.patch: wgpu panics on any error once the GPU device is lost (an
# NVIDIA Xid 13 on a config reload, 2026-12-23), and Pinnacle goes down with Snowcap.
# Logs it and draws on the CPU until the next login. Not on a new device: NVIDIA's
# driver segfaults making a swapchain on one. Applies after snowcap-motion.patch.
# drop when: snowcap survives a lost device upstream.
#
# unlock-redraw.patch: unlocking the session never asks for a new frame, so each
# monitor keeps the last thing shown under the lock (grey after the auto-login lock)
# until the pointer enters it. Redraws every output on unlock. Server only.
# drop when: SessionLockHandler::unlock schedules a render upstream.
#
# log-level.patch: the file log is fixed at debug and ignores RUST_LOG, so
# every frame's NVIDIA "Buffer detailed info" notes went to disk (99% of the log,
# up to 1 GB an hour). Info for the libraries, debug for Pinnacle and Snowcap.
# drop when: the file log's level is configurable upstream.
#
# vulkan-loader: upstream leaves it out of runtimeDependencies, so Snowcap finds no
# GPU and falls back to tiny-skia without a word, drawing everything on the CPU.
# drop when: upstream's package lists it.
#
# The Lua client is its own derivation (passthru.lua-client-api, sourceRoot
# api/lua) and installs the .proto files the Lua side compiles at runtime; a
# field missing there is silently dropped, so it gets the same patch. Both that
# .proto copy and layer.lua live under ../../snowcap (reached through the
# api/lua/pinnacle/snowcap symlink), hence patching from the repo root.
{ inputs, ... }: _final: prev: {
  pinnacle = (prev.callPackage "${inputs.pinnacle}/nix/packages/default.nix" {
    # What nixpkgs builds 0.2.4 against; smithay's display-info crate wants the 0.3 API.
    libdisplay-info = prev.libdisplay-info_0_3;
  }).overrideAttrs (
    old:
    let
    luaClient = old.passthru.lua-client-api.overrideAttrs (lold: {
      nativeBuildInputs = (lold.nativeBuildInputs or [ ]) ++ [ prev.patchutils ];
      # The 0.2.2 rockspec upstream packages with predates snowcap.popup, .signal and
      # widget.{base,operation,signal}; without them require("snowcap") fails and the
      # config silently runs with no shell.
      knownRockspec = "${inputs.pinnacle}/api/lua/pinnacle-api-dev-1.rockspec";
      # nixpkgs' lua packages are newer than the rockspec's `~>` pins.
      postConfigure = (lold.postConfigure or "") + ''
        substituteInPlace "$rockspecFilename" \
          --replace-fail '"compat53 ~> 0.14"' '"compat53 >= 0.14"' \
          --replace-fail '"cqueues ~> 20200726"' '"cqueues >= 20200726"' \
          --replace-fail '"lua-protobuf ~> 0.5"' '"lua-protobuf >= 0.5"' \
          --replace-fail '"luaposix ~> 36.3"' '"luaposix >= 36.3"'
      '';
      postUnpack = (lold.postUnpack or "") + ''
        chmod -R u+w "''${sourceRoot%/api/lua}"
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/pr422-touch.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/snowcap-output.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/window-corners.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/snap-groups.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/snowcap-stack.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/gestures.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        filterdiff -p1 -i 'api/*' -i 'snowcap/api/*' ${./pinnacle/snowcap-motion.patch} | patch -d "''${sourceRoot%/api/lua}" -p1
        # The compiled schema goes to a fixed /tmp path: on a two-user machine the
        # second account can't overwrite the first's and silently loads its copy,
        # stale after any Pinnacle bump. Keep it in the user's runtime dir.
        for api in pinnacle:"$sourceRoot/pinnacle" snowcap:"''${sourceRoot%/api/lua}/snowcap/api/lua/snowcap"; do
          name=''${api%%:*}
          substituteInPlace "''${api#*:}/grpc/protobuf.lua" \
            --replace-fail "--descriptor_set_out=/tmp/$name.pb " "--descriptor_set_out=\" .. (os.getenv(\"XDG_RUNTIME_DIR\") or \"/tmp\") .. \"/$name.pb " \
            --replace-fail "io.open(\"/tmp/$name.pb\"" "io.open((os.getenv(\"XDG_RUNTIME_DIR\") or \"/tmp\") .. \"/$name.pb\""
        done
      '';
    });
    in
    {
    # Upstream's integration tests share one global client, so they flake when
    # run in parallel and would randomly fail a rebuild.
    cargoTestFlags = old.cargoTestFlags ++ [ "--test-threads=1"
      # Races test teardown: layout/v1.rs tokio::spawns after the test's runtime is
      # gone ("no reactor running"), upstream code, failed one rebuild of an
      # unchanged patch set. Drop when that spawn moves inside the runtime.
      "--skip" "api::window::window_handle_toggle_maximized" ];
    patches = (old.patches or [ ]) ++ [
      ./pinnacle/pr422-touch.patch
      ./pinnacle/touch-rotation.patch
      ./pinnacle/virtual-pointer.patch
      ./pinnacle/snowcap-output.patch
      ./pinnacle/window-corners.patch
      ./pinnacle/layer-popups.patch
      ./pinnacle/snap-groups.patch
      ./pinnacle/snowcap-stack.patch
      ./pinnacle/gestures.patch
      ./pinnacle/touch-cursor-follow.patch
      ./pinnacle/osk-protocols.patch
      ./pinnacle/snowcap-layer-configure.patch
      ./pinnacle/output-resize-maximized.patch
      ./pinnacle/snowcap-motion.patch
      ./pinnacle/snowcap-gpu-lost.patch
      ./pinnacle/unlock-redraw.patch
      ./pinnacle/log-level.patch
    ];
    runtimeDependencies = (old.runtimeDependencies or [ ]) ++ [ prev.vulkan-loader ];
    # The server's own nativeBuildInputs (and so its check phase) use the same
    # patched client the wrapper puts on PATH.
    nativeBuildInputs =
      builtins.filter (x: x != old.passthru.lua-client-api) old.nativeBuildInputs ++ [ luaClient ];
    passthru = old.passthru // {
      lua-client-api = luaClient;
    };
    }
  );
}
