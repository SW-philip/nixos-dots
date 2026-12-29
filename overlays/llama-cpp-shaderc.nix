# llama.cpp 1.2.0's Vulkan backend builds its own shaderc and downloads the
# source mid-build, which the sandbox blocks. Hands it nixpkgs' sources instead,
# as in nixpkgs PR 605331. whisper-cpp builds against the same llama-cpp.
# drop when: nixpkgs-unstable's llama-cpp sets GGML_VULKAN_SHADERC_SOURCE_DIR.
_:
final: prev:
let
  inherit (prev.lib) optionals;
  shadercSources = final.runCommand "llama-cpp-shaderc-sources" { } ''
    cp -r --no-preserve=mode ${final.shaderc.src} $out
    ln -s ${final.glslang.src} $out/third_party/glslang
    ln -s ${final.spirv-tools.src} $out/third_party/spirv-tools
    ln -s ${final.spirv-headers.src} $out/third_party/spirv-headers
  '';
in
{
  llama-cpp = prev.llama-cpp.overrideAttrs (old:
    let
      # CPU-only builds stay untouched so they keep coming from the binary cache.
      vulkan = builtins.elem "-DGGML_VULKAN:BOOL=TRUE" old.cmakeFlags;
    in
    {
      nativeBuildInputs = old.nativeBuildInputs ++ optionals vulkan [ final.python3 ];
      cmakeFlags = old.cmakeFlags ++ optionals vulkan [
        "-DGGML_VULKAN_SHADERC_SOURCE_DIR:STRING=${shadercSources}"
      ];
    });
}
