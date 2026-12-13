{ config, lib, ... }: {
  imports = [ ./sops-registry.nix ];
  # sqlch reads these under /run/secrets. Add a key before listing it here:
  # `sops secrets/shared.yaml`. The *_env ones are KEY=value blocks:
  #   podcastindex_env: |
  #     PODCASTINDEX_API_KEY=...
  #     PODCASTINDEX_API_SECRET=...
  sops.secrets = lib.genAttrs [
    "spotify_env"
    "jellyfin_api_key"
    "podcastindex_env"
  ] (_: {
    sopsFile = ../secrets/shared.yaml;
    owner    = config.myConfig.user;
  }) // {
    # Weather is the one secret the kid account's rail reads; the rest stay owner-only.
    openweathermap_api_key = {
      sopsFile = ../secrets/shared.yaml;
      owner    = config.myConfig.user;
      group    = "users";
      mode     = "0440";
    };
  };
}
