# Key prompts follow you: while you're ssh'd in from the peer host with its
# agent forwarded, ssh here signs with the peer's agent, so its passphrase
# dialog pops up on the screen you're actually at. With no live forwarded
# agent, it falls through to this host's gcr-ssh-agent as before.
#
# SSH_AUTH_SOCK points at a socket-activated switcher that decides per
# connection, so long-lived processes (tmux panes, claude) pick up a
# forwarded agent that appeared after they started.
{ pkgs, lib, config, inventory, ... }:
let
  peer = config.myConfig.peer;
  # Each workstation's GitHub key (identities/prepko.nix authorizes the same two).
  githubKeys = {
    desktop = "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY";
    surface = "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY";
  };
  keyBlob = key: lib.elemAt (lib.splitString " " key) 1;

  # Commits are signed by whichever workstation's GitHub key the agent holds, so
  # signing prompts follow you like every other one.
  signKey = pkgs.writeShellScript "git-sign-key" ''
    ${pkgs.openssh}/bin/ssh-add -L | ${pkgs.gawk}/bin/awk '
      ${lib.concatMapStringsSep " || " (k: ''$2 == "${keyBlob k}"'') (lib.attrValues githubKeys)} {
        print "key::" $1 " " $2; found = 1; exit
      }
      END {
        if (!found) { print "git-sign-key: the agent holds neither workstation GitHub key" > "/dev/stderr"; exit 1 }
      }'
  '';

  pick = pkgs.writeShellScript "agent-pick" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.openssh pkgs.socat ]}
    # sshd's forwarded agents, newest login first; skip dead ones left by
    # dropped connections (ssh-add -l: 0 keys, 1 none, 2 can't connect).
    # OpenSSH 10.1 moved them from /tmp/ssh-*/ to ~/.ssh/agent/.
    for s in $(ls -td "$HOME"/.ssh/agent/s.* /tmp/ssh-*/agent.* 2>/dev/null); do
      [ -S "$s" ] && [ -O "$s" ] || continue
      SSH_AUTH_SOCK=$s timeout 2 ssh-add -l >/dev/null 2>&1
      [ $? -le 1 ] && exec socat STDIO UNIX-CONNECT:"$s"
    done
    exec socat STDIO UNIX-CONNECT:"$XDG_RUNTIME_DIR/gcr/ssh"
  '';
in
{
  systemd.user.sockets.agent-pick = {
    Unit.Description = "ssh-agent switcher (forwarded agent, else gcr)";
    Socket = {
      ListenStream = "%t/agent-pick.sock";
      SocketMode = "0600";
      Accept = true;
    };
    Install.WantedBy = [ "sockets.target" ];
  };
  systemd.user.services."agent-pick@" = {
    Unit.Description = "ssh-agent switcher connection";
    Service = {
      ExecStart = "${pick}";
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";
    };
  };

  systemd.user.sessionVariables.SSH_AUTH_SOCK = lib.mkForce "\${XDG_RUNTIME_DIR}/agent-pick.sock";
  # After base.nix's fallback: always the switcher, even over a forwarded ssh
  # login (the switcher prefers that forward anyway).
  programs.zsh.initContent = lib.mkOrder 1600 ''
    [[ -S $XDG_RUNTIME_DIR/agent-pick.sock ]] && export SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/agent-pick.sock
  '';

  programs.ssh.settings = {
    # Forward this host's agent only to the peer, and only from a terminal:
    # fleet-status/tree-sync/goodnight hops have no tty on stderr, so a
    # background job never hands the peer an agent that prompts over here.
    agent-forward = lib.hm.dag.entryBefore [ "*" ] {
      header = ''Match host ${lib.concatStringsSep "," ([ peer inventory.${peer}.ts ] ++ lib.optional (inventory.${peer}.ip != null) inventory.${peer}.ip)} exec "[ -t 2 ]"'';
      ForwardAgent = "yes";
    };
    # The peer's public key first: through a forwarded agent it signs (prompt on
    # the peer); locally it isn't loaded and has no private half, so ssh skips
    # it for our own key. Ours first would make ssh ask for its passphrase in
    # the terminal whenever the agent is the peer's.
    "github.com".IdentityFile = lib.mkForce [ "~/.ssh/github-${peer}.pub" "~/.ssh/id_ed25519" ];
  };
  home.file.".ssh/github-${peer}.pub".text = githubKeys.${peer} + "\n";

  # A user.signingkey in ~/.gitconfig would override defaultKeyCommand.
  programs.git = {
    enable = true;
    settings = {
      commit.gpgsign = true;
      gpg.format = "ssh";
      gpg.ssh.defaultKeyCommand = "${signKey}";
      gpg.ssh.allowedSignersFile = "${pkgs.writeText "allowed-signers"
        (lib.concatMapStrings (k: "* ${k}\n") (lib.attrValues githubKeys))}";
    };
  };
}
