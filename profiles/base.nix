{ inputs, pkgs, lib, config, ... }:
let
  pythonEnv = import ./python-env.nix pkgs;
in
{
  imports = [
    ./session.nix
    ../home/downloaders.nix
    ../home/zsh
    ../home/firefox
    ../home/tmux
    ../home/fastfetch
    ../home/goodnight-jobs.nix
    ../home/hrzn-welcome.nix
    ../home/commands.nix
    ../home/demo-mode.nix
    ../home/shared-apps
  ];

  home.file.".local/bin/zed".source = config.lib.file.mkOutOfStoreSymlink "${config.home.profileDirectory}/bin/zeditor";

  # Language servers on zeditor's PATH: Zed's own ruff download is a generic
  # dynamically linked binary that can't run here (no nix-ld). The settings
  # merge keeps drmis's theme key.
  programs.zed-editor = {
    enable = true;
    extraPackages = with pkgs; [ nixd ruff basedpyright shellcheck bash-language-server ];
    userSettings.languages.Nix.language_servers = [ "nixd" "!nil" ];
  };

  ########################################
  # Programs
  ########################################
  programs = {
    mpv = {
      enable  = true;
      scripts = [ pkgs.mpvScripts.mpris ];
    };

    btop.enable      = true;
    yazi = { enable = true; shellWrapperName = "yy"; };
    zoxide.enable    = true;
    # Atuin owns Ctrl-R. Load order already lets atuin's bindkey win (fzf's zsh
    # init is mkOrder 910, atuin's 1000), but home-manager warns unless fzf's
    # own binding is disabled, so state the ownership outright.
    fzf = {
      enable = true;
      historyWidget.command = "";
    };
    gpg.enable       = true;
  };

  services.gpg-agent = {
    enable = true;
    pinentry.package = pkgs.pinentry-gnome3;
  };

  # SSH keys live in gcr-ssh-agent (gnome-keyring, roles/niri.nix), not a second agent.
  systemd.user.sessionVariables.SSH_AUTH_SOCK = "\${XDG_RUNTIME_DIR}/gcr/ssh";
  # ssh logins don't import the user manager's env; a forwarded agent still wins.
  programs.zsh.initContent = lib.mkAfter ''
    [[ -z $SSH_AUTH_SOCK && -S $XDG_RUNTIME_DIR/gcr/ssh ]] && export SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/gcr/ssh
  '';


  ########################################
  # yt-dlp
  ########################################
  xdg.configFile."yt-dlp/config".text = ''
    --downloader aria2c
    --downloader-args "aria2c:-x 16 -s 16 -k 1M"
    --concurrent-fragments 5
  '';

  ########################################
  # Packages
  ########################################
  home.packages = with pkgs; [
    git neovim wget
    jq ripgrep fd bat
    gitleaks unzip resvg
    ouch
    mame-tools pythonEnv
    grim slurp wl-clipboard
    cliphist
    ffmpeg mediainfo vlc playerctl libnotify
    (writeShellScriptBin "sfx" ''
      # sfx <name>: play assets/sounds/<name>.wav (e.g. sfx error)
      exec ${pipewire}/bin/pw-play ${../assets/sounds}/"$1".wav
    '')
    (writeShellScriptBin "midiplay" ''
      exec ${fluidsynth}/bin/fluidsynth -a pulseaudio -q -i \
        ${soundfont-fluid}/share/soundfonts/FluidR3_GM2-2.sf2 "$@"
    '')

    libreoffice
    nemo
    (symlinkJoin {
      name = "ghostty-random-cursor";
      paths = [ ghostty ];
      nativeBuildInputs = [ makeWrapper ];
      # Cursor colour is picked per window from palette slots 1-6 of the live
      # (drmis-themed) config, so no shader / idle redraw is needed.
      postBuild = ''
        wrapProgram $out/bin/ghostty --run '
          c=$(sed -n "s/^palette = [1-6]=//p" "$HOME/.config/ghostty/config" 2>/dev/null | shuf -n1)
          case " $* " in *" --cursor-color"*) ;; *) [ -n "$c" ] && set -- "--cursor-color=$c" "$@" ;; esac'
      '';
    })

    eza sshfs yt-dlp aria2 imagemagick
    delta lazygit gh tealdeer nix-your-shell comma
    dua mtr sqlite nodejs nvd nix-output-monitor
    nwg-look uv

    # MIDI songwriting: vmpk sends notes, fluidsynth (see `synth`) makes sound
    vmpk fluidsynth qpwgraph qsynth soundfont-fluid
    helio-workstation hydrogen

    (writeShellScriptBin "synth" ''
      exec ${fluidsynth}/bin/fluidsynth -a pipewire -m alsa_seq \
        ${soundfont-generaluser-gs}/share/soundfonts/GeneralUser-GS.sf2 "$@"
    '')
  ] ++ lib.optionals config.myConfig.isDesktop [
    # heavy (~1 GB together) and only useful on the desktop's speakers/screen
    easyeffects
    kdePackages.kdenlive
  ];

}
