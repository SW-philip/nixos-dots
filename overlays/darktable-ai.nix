# darktable 5.6's AI tools (object mask, neural restore) sit behind USE_AI,
# which nixpkgs leaves off. Point it at nixpkgs' onnxruntime with
# ONNXRUNTIME_OFFLINE so cmake never tries its own download. CPU-only onnxruntime;
# the models are fetched at runtime from darktable's preferences > AI. darktable
# dlopens ORT by bare filename (for AppImages); bake in the store path instead.
# drop when: nixpkgs builds darktable with USE_AI on.
{ ... }:
_final: prev: {
  darktable = prev.darktable.overrideAttrs (old: {
    buildInputs = (old.buildInputs or [ ]) ++ [ prev.onnxruntime prev.libarchive ];
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/ai/CMakeLists.txt \
        --replace-fail 'ORT_LIBRARY_PATH="''${_ORT_LIB_NAME}"' 'ORT_LIBRARY_PATH="''${ONNXRuntime_LIBRARIES}"'
    '';
    cmakeFlags = (old.cmakeFlags or [ ]) ++ [
      "-DUSE_AI=ON"
      "-DONNXRUNTIME_OFFLINE=ON"
    ];
  });
}
