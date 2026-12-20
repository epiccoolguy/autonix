{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  imports = [ ./common.nix ];

  home.username = "miguel";
  home.homeDirectory = "/Users/miguel";

  # nix-darwin's root GC (Sundays 03:15) sweeps the store but leaves this user's profile generations
  # (~/.local/state/nix/profiles): expire those just before it. Not nix-collect-garbage as this user: its
  # store sweep fails on macOS-protected .app bundles ("Operation not permitted"). Not home-manager's
  # nix.gc: on darwin it passes its options to launchd as one argument.
  launchd.agents.nix-expire-generations = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    config = {
      ProgramArguments = [
        "/bin/sh"
        "-c"
        ''
          rc=0
          for p in "$HOME"/.local/state/nix/profiles/*; do
            case "$p" in *-link) continue ;; esac
            ${pkgs.nix}/bin/nix-env --profile "$p" --delete-generations 14d \
              || { echo "$(date): failed to expire generations of $p" >&2; rc=1; }
          done
          exit "$rc"
        ''
      ];
      StartCalendarInterval = [
        {
          Weekday = 0;
          Hour = 2;
          Minute = 45;
        }
      ];
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/nix-expire-generations.log";
    };
  };

  # Ghostty runs on the Mac; the NixOS desktop is reached over ssh from it.
  programs.ghostty = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    # The app comes from the homebrew cask; nixpkgs ghostty is broken on darwin.
    package = null;
    settings = {
      # Left Option acts as Meta (word jumps, Claude Code Option shortcuts);
      # right Option still types special characters.
      macos-option-as-alt = "left";
      theme = "light:GitHub Light Default,dark:GitHub Dark Default";
      # Remotes lack the xterm-ghostty terminfo, breaking rendering and
      # cursor handling over ssh: install it on the remote when possible,
      # else fall back to TERM=xterm-256color. Unlisted features keep their
      # defaults.
      shell-integration-features = "ssh-env,ssh-terminfo";
      # Ghostty's default shift+enter sends a bare CR, so Claude Code submits
      # instead of inserting a newline; send ESC+CR (option+enter's sequence)
      # so it inserts one.
      keybind = [
        "shift+enter=text:\\x1b\\r"
        # Browser-style tab switching.
        "opt+cmd+left=previous_tab"
        "opt+cmd+right=next_tab"
      ];
    };
  };

  # macOS has no "default terminal" setting; the closest is claiming the
  # LaunchServices types Terminal.app owns by default: double-clicked .command
  # and .tool scripts and bare unix executables. Ghostty declares no ssh://
  # URL scheme, so those links are out of reach. duti writes are idempotent.
  home.activation.defaultTerminal = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      for type in .command .tool public.unix-executable; do
        $DRY_RUN_CMD ${pkgs.duti}/bin/duti -s com.mitchellh.ghostty "$type" all
      done
    ''
  );

  # Applies when the machine is (re)created; this Mac has 8 GB.
  xdg.configFile."containers/containers.conf".enable = pkgs.stdenv.hostPlatform.isDarwin;
  xdg.configFile."containers/containers.conf".text = ''
    [machine]
    memory = 3072
  '';

  home.packages = with pkgs; [
    wireguard-tools
    # The mlzw repos' toolchain, on PATH everywhere instead of per-repo devShells (mlzw-infra#454).
    actionlint
    age
    cilium-cli
    cosign
    crane
    grype # the triage's deployed-image scan (mlzw-infra decisions/0049 §5)
    kubeconform
    kustomize
    podman-compose
    prometheus.cli # promtool, for mlzw-infra's alert-rule checks
    sops
    # The mlzw repos use yq-go syntax; common.nix's python yq keeps the name elsewhere.
    (lib.hiPrio yq-go)
    # Owner admin access to mlzw-hp (mlzw-infra decisions/0020): runs one command with the
    # admin kubeconfig, read from 1Password behind its approval and kept only in a temp file
    # for that command. The ambient KUBECONFIG stays the read-only agent one.
    (writeShellScriptBin "mlzw-admin" ''
      set -euo pipefail
      [ $# -gt 0 ] || { echo "usage: mlzw-admin <command> [args...], e.g. mlzw-admin kubectl get nodes" >&2; exit 2; }
      f="$(mktemp)"
      trap 'rm -f "$f"' EXIT
      op read "''${MLZW_ADMIN_KUBECONFIG_REF:-op://Private/mlzw-hp-admin-kubeconfig/notesPlain}" >"$f"
      KUBECONFIG="$f" "$@"
    '')
  ];

  # mlzw nodes: the cluster key is served by the 1Password SSH agent with approval per use, so
  # an agent session cannot reach a node's admin credential on its own (mlzw-infra decisions/0020).
  programs.ssh.settings."172.22.20.* 172.17.20.* 10.10.20.*" =
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
      {
        IdentityAgent = "\"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock\"";
      };

  programs.vscode.profiles.default.extensions = with pkgs.vscode-marketplace; [
    anthropic.claude-code
    anthropic.url-content-opener
    google.google-antigravity
    mistralai.mistral-vibe-code
    openai.chatgpt
    openai.codex-audio
  ];

  # No personal Copilot subscription: disable VS Code's built-in AI/Copilot UI.
  programs.vscode.profiles.default.userSettings = {
    "chat.disableAIFeatures" = true;
    # Run Claude Code in an integrated terminal instead of the webview, which
    # avoids the sidebar/panel relocation issues with the view UI.
    "claudeCode.useTerminal" = true;
  };

  # Cmd+Shift+I opens Claude Code in a terminal (mirrors the Copilot CLI on corporate).
  programs.vscode.profiles.default.keybindings = [
    {
      key = "shift+cmd+i";
      command = "-workbench.action.chat.open";
    }
    {
      key = "shift+cmd+i";
      command = "claude-vscode.terminal.open";
    }
  ];

  programs.git.settings.user.email = "miguel@loafoe.dev";

  # Mistral Vibe (brew formula in darwin/miguel.nix), same pattern as Codex: global
  # instructions plus config from this repo. Skills are already shared via
  # ~/.agents/skills, which Vibe also reads. Per-file links keep runtime state (logs,
  # caches, trusted_folders.toml) user-owned; secrets stay in ~/.vibe/.env, never here.
  # config.toml links to the checkout, so /config edits in Vibe land in this repo.
  # Vibe rewrites config.toml in its own format and drops comments, so the file is kept in
  # that format with its notes here: its MCP servers match Claude Code (home/common.nix) and
  # agy (home/antigravity/mcp_config.json), with absolute commands and an explicit PATH since
  # the Vibe app starts without a login shell; github authenticates only when Vibe starts
  # from a shell that exported GITHUB_PAT from ~/.env; thinking matches Codex's
  # model_reasoning_effort (home/codex/config.toml).
  home.file = {
    ".vibe/AGENTS.md".source = ./AGENTS.md;
    ".vibe/config.toml" = {
      source = config.lib.file.mkOutOfStoreSymlink "${config.lib.autonix.repo}/home/vibe/config.toml";
      force = true;
    };
  };

  # miguel-only like the codex cask it drives.
  programs.claude-code.plugins.codex = "${inputs.codex-plugin-cc}/plugins/codex";

  # Official OVHcloud MCP hub, scoped to the domain section (zones, records, DNSSEC) for
  # external DNS. OAuth via /mcp, so no secret here. Left out of the permission allowlist:
  # the section also edits and orders domains, so every call prompts.
  programs.claude-code.mcpServers.ovh = {
    type = "http";
    url = "https://mcp.eu.ovhcloud.com/mcp/v1_domain";
  };

  # Weekly renewal of the 30-day mlzw agent credentials the MCP servers use (kubeconfig,
  # Argo CD and Grafana tokens), via mlzw-infra's script. Needs the LAN or VPN; a missed
  # run (asleep) runs on wake. Failures raise a notification so nothing expires unnoticed.
  # Scheduled jobs run on the Mac only, so the desktop never runs them twice.
  launchd.agents.renew-agent-tokens = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    config = {
      ProgramArguments = [
        "${pkgs.writeShellScript "renew-agent-tokens" ''
          echo "== $(date)"
          if ! ${config.home.homeDirectory}/github.com/epiccoolguy/mlzw-infra/scripts/renew-agent-tokens.sh; then
            /usr/bin/osascript -e 'display notification "See ~/Library/Logs/renew-agent-tokens.log" with title "mlzw agent token renewal failed"'
            exit 1
          fi
        ''}"
      ];
      StartCalendarInterval = [
        {
          Weekday = 1;
          Hour = 9;
          Minute = 0;
        }
      ];
      RunAtLoad = false;
      EnvironmentVariables = {
        HOME = config.home.homeDirectory;
        PATH = "/etc/profiles/per-user/miguel/bin:/opt/homebrew/bin:/usr/bin:/bin";
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/renew-agent-tokens.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/renew-agent-tokens.log";
    };
  };

  # The desktop has no terminal open: Remote Control runs as a service so the Claude app can
  # start sessions on it, each in its own worktree. It serves a clone of its own: Remote Control
  # refuses a folder an interactive session already serves, and home-directory trust is never
  # saved. Lingering (nixos/miguel.nix) starts it at boot.
  systemd.user.services.claude-remote-control = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Claude Code Remote Control";
    Service = {
      # A login shell gives sessions the same PATH and session variables as a terminal.
      ExecStart = "${lib.getExe pkgs.zsh} -lc ${pkgs.writeShellScript "claude-remote-control" ''
        dir=${config.xdg.stateHome}/remote-control/autonix
        if [ ! -d "$dir/.git" ]; then
          rm -rf "$dir.tmp"
          git clone -q https://github.com/epiccoolguy/autonix.git "$dir.tmp" && mv "$dir.tmp" "$dir" || exit 1
        fi
        # Starts from origin/master, like renovate-triage's clone; a failed fetch keeps the last one.
        cd "$dir" && { git fetch -q origin && git checkout -q -f --detach origin/master || true; }
        exec claude remote-control --name Miguels-Desktop --spawn worktree --no-create-session-in-dir
      ''}";
      Restart = "always";
      RestartSec = 30;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Daily Renovate triage (mlzw-infra decisions/0021): headless Claude runs the repo's
  # /renovate-triage skill as the mlzw-agent App with read-only cluster access. Local, not a
  # cloud routine, because verifying a deploy needs the LAN-only cluster and Argo. A missed
  # run (asleep) runs on wake; failures raise a notification. It runs from its own clone at
  # origin/master, so the state of the working checkout (a branch, a detached HEAD) never blocks it.
  # Claude signs in with the long-lived `claude setup-token` token, which the owner keeps in the
  # login keychain (service claude-code-oauth-token); an interactive sign-in expires within weeks.
  launchd.agents.renovate-triage = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    config = {
      ProgramArguments = [
        "${pkgs.writeShellScript "renovate-triage" ''
          echo "== $(date)"
          # Grype's ghcr read token for the deployed-image scan (mlzw-infra decisions/0049 §5):
          # only these lines of ~/.env reach the run, not the other secrets there.
          set -a
          source <(grep '^GRYPE_REGISTRY_AUTH_[A-Z]*=' "$HOME/.env" 2>/dev/null)
          set +a
          dir=${config.home.homeDirectory}/.local/state/renovate-triage/mlzw-infra
          if ! { [ -d "$dir/.git" ] || git clone -q https://github.com/mlzw-dev/mlzw-infra.git "$dir"; } ||
            ! cd "$dir" ||
            ! { git fetch -q origin && git checkout -q -f --detach origin/master && git clean -qfd; } ||
            ! CLAUDE_CODE_OAUTH_TOKEN="$(/usr/bin/security find-generic-password -a ${config.home.username} -s claude-code-oauth-token -w)" ||
            ! export CLAUDE_CODE_OAUTH_TOKEN ||
            ! /opt/homebrew/bin/claude -p "/renovate-triage" \
            --allowedTools "Bash Read Grep Glob Skill"; then
            /usr/bin/osascript -e 'display notification "See ~/Library/Logs/renovate-triage.log" with title "mlzw Renovate triage failed"'
            exit 1
          fi
        ''}"
      ];
      StartCalendarInterval = [
        {
          Hour = 10;
          Minute = 0;
        }
      ];
      RunAtLoad = false;
      EnvironmentVariables = {
        HOME = config.home.homeDirectory;
        PATH = "/etc/profiles/per-user/miguel/bin:/opt/homebrew/bin:/usr/bin:/bin";
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/renovate-triage.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/renovate-triage.log";
    };
  };
}
