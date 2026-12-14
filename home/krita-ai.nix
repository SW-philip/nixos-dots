{ pkgs, ... }:

# Krita + the AI Diffusion plugin (generative fill, upscale-and-refine).
# The plugin installs and runs its own ComfyUI ("Local Managed Server") with
# uv-downloaded Python and CUDA torch wheels, which expect an FHS system, so
# Krita runs inside one and the server it spawns inherits it. Server, models and
# settings live in ~/.local/share/krita/ai_diffusion (needs ~16 GB minimal).
let
  version = "2.0.1";

  plugin = pkgs.fetchzip {
    url = "https://github.com/Acly/krita-ai-diffusion/releases/download/v${version}/krita_ai_diffusion-${version}.zip";
    hash = "sha256-nDCJqr0N7RnHfy4l0OZG2dtREpO2aAppRiGr2RSovlo=";
    stripRoot = false;
  };

  kritaFhs = pkgs.buildFHSEnv {
    name = "krita";
    targetPkgs = p: with p; [
      krita
      stdenv.cc.cc.lib zlib glib libGL
      libsm libice libxrender libxext libx11
      curl wget git cacert
    ];
    # LD_LIBRARY_PATH: the NVIDIA userspace driver (libcuda) for torch.
    # SSL_CERT_FILE: uv's standalone Python looks for /etc/ssl/cert.pem, which
    # NixOS doesn't have; without it every fetch fails and the connect stalls
    # for about a minute while the server retries.
    profile = ''
      export LD_LIBRARY_PATH=/run/opengl-driver/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
      export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
      export REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
    '';
    runScript = "${pkgs.krita}/bin/krita";
    extraInstallCommands = ''
      ln -s ${pkgs.krita}/share $out/share
    '';
  };
in
{
  home.packages = [ kritaFhs ];

  # recursive: Krita writes alongside the plugin in pykrita/
  home.file.".local/share/krita/pykrita" = {
    source = plugin;
    recursive = true;
  };
}
