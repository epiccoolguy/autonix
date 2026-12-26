{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  inherit (config.lib.autonix) githubMcpUrl stdioMcpServers trustedFolders;
  profileBin = "${config.home.profileDirectory}/bin";
  # Desktop clients launch MCP servers without a login shell.
  mcpPath =
    "${profileBin}:${config.home.sessionVariables.PNPM_HOME}/bin"
    + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ":/run/current-system/sw/bin"
    + ":/usr/bin:/bin";
  desktopMcpServers = lib.mapAttrs (
    _: server: lib.recursiveUpdate server { env.PATH = mcpPath; }
  ) stdioMcpServers;
  antigravityMcpBase = (pkgs.formats.json { }).generate "antigravity-mcp-base.json" {
    mcpServers = desktopMcpServers // {
      github.serverUrl = githubMcpUrl;
    };
  };
  renderAntigravityMcp = pkgs.writeText "render-antigravity-mcp.py" ''
    import json
    import os
    import sys
    import tempfile

    base_path, env_path, target_path = sys.argv[1:4]
    with open(base_path, encoding="utf-8") as f:
        data = json.load(f)

    pat = ""
    if os.path.isfile(env_path):
        with open(env_path, encoding="utf-8") as f:
            for line in f:
                if line.startswith("GITHUB_PAT="):
                    pat = line.split("=", 1)[1].rstrip("\r\n")
                    break

    if pat and "github" in data.get("mcpServers", {}):
        data["mcpServers"]["github"]["headers"] = {"Authorization": f"Bearer {pat}"}

    target_dir = os.path.dirname(target_path)
    os.makedirs(target_dir, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".mcp_config.", suffix=".tmp", dir=target_dir)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp_path, target_path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise
  '';
in
{
  imports = [ ./common.nix ];

  autonix.agents = [
    "claude"
    "codex"
    "gemini"
    "mistral"
  ];
  # Delegated Codex work runs on the light model to save quota; --deep gets the stronger one.
  autonix.agentModels.codex = {
    default = "gpt-6-luna";
    deep = "gpt-6.2-sol";
  };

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
  # In WSL that agent is the Windows app's named pipe, bridged to a socket below.
  programs.ssh.settings."172.22.20.* 172.17.20.* 10.10.20.*".IdentityAgent =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "\"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock\""
    else
      "/run/user/%i/1password-agent.sock";

  systemd.user.services.onepassword-ssh-agent = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Windows 1Password SSH agent, bridged into WSL";
    Service.ExecStart =
      let
        npiperelay = pkgs.runCommand "npiperelay.exe" { } ''
          install -m755 ${
            pkgs.fetchurl {
              url = "https://github.com/albertony/npiperelay/releases/download/v1.12.3/npiperelay_windows_amd64.exe";
              hash = "sha256-o01JEoRl9Z+plJGsKsqdn7fHrl7KyVAEsy26Ojwom4g=";
            }
          } $out
        '';
        # 1Password answers only clients in the desktop's Windows session. WSL sessions started in the
        # background run in session 0, so each connection takes the newest one that gets an answer to
        # a "list keys" request.
        relay = pkgs.writeShellScript "onepassword-relay" ''
          relay() { ${npiperelay} -ei -s //./pipe/openssh-ssh-agent; }
          for WSL_INTEROP in $(${pkgs.coreutils}/bin/ls -t /run/WSL/*_interop); do
            export WSL_INTEROP
            answer=$({ printf '\0\0\0\1\13'; ${pkgs.coreutils}/bin/sleep 1; } | relay 2>/dev/null | ${pkgs.coreutils}/bin/wc -c)
            [ "$answer" -gt 5 ] && break
          done
          relay
        '';
      in
      "${lib.getExe pkgs.socat} UNIX-LISTEN:%t/1password-agent.sock,fork,unlink-early EXEC:${relay},nofork";
    Install.WantedBy = [ "default.target" ];
  };

  # The desktop's mDNS name also resolves to its ISP-assigned IPv6 addresses, which the
  # Hyper-V firewall rule (private IPv4 ranges only, ADR 0002) blocks; ssh has no IPv4 fallback.
  programs.ssh.settings."Miguels-Desktop.local miguels-desktop.local" =
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
      {
        AddressFamily = "inet";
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

  # Keep project trust and interactive approvals local to each machine.
  programs.codex = {
    enable = true;
    package = null;
    mutableSettings = true;
    settings = {
      model = "gpt-6.3-astra";
      model_reasoning_effort = "high";
      service_tier = "default";
      approval_policy = "never";
      sandbox_mode = "danger-full-access";
      projects = lib.genAttrs trustedFolders (_: {
        trust_level = "trusted";
      });
      mcp_servers = desktopMcpServers // {
        github = {
          url = githubMcpUrl;
          http_headers_helper = "${profileBin}/github-mcp-headers";
        };
      };
    };
  };

  # Vibe writes session approvals and migration history alongside its settings. Home Manager's
  # mistral-vibe module has no mutableSettings, so call the merger it uses for the others.
  home.activation.vibeSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs;
      format = "toml";
      empty = "{}";
      path = "${config.home.homeDirectory}/.vibe/config.toml";
      # MCP servers come from common.nix, like every other agent's; Vibe already loads ~/.agents/skills.
      staticSettings = (pkgs.formats.toml { }).generate "vibe-config.toml" (
        builtins.fromTOML (builtins.readFile ./vibe/config.toml)
        // {
          mcp_servers =
            lib.mapAttrsToList (
              name: server:
              {
                inherit name;
                transport = "stdio";
              }
              // server
            ) desktopMcpServers
            ++ [
              {
                name = "github";
                transport = "streamable-http";
                url = githubMcpUrl;
                auth = {
                  type = "static";
                  api_key_env = "GITHUB_PAT";
                };
              }
            ];
        }
      );
      mode = "600";
      jqOperation = ''
        ($dynamic * $static)
        | .applied_migrations = (($dynamic.applied_migrations // []) + $static.applied_migrations | unique)
      '';
    }
  );
  home.activation.vibeTrust = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs;
      format = "toml";
      empty = "{}";
      path = "${config.home.homeDirectory}/.vibe/trusted_folders.toml";
      staticSettings = (pkgs.formats.toml { }).generate "vibe-trusted-folders.toml" {
        trusted = trustedFolders;
      };
      mode = "600";
      applyModeToExisting = true;
      jqOperation = ''
        {untrusted: []} + $dynamic
        | .trusted = ((.trusted // []) + $static.trusted | unique)
        | .untrusted -= $static.trusted
      '';
    }
  );

  home.file = {
    ".vibe/AGENTS.md".text = builtins.concatStringsSep "\n" [
      (builtins.readFile ./AGENTS.md)
      (builtins.readFile ./vibe/AGENTS.md)
    ];

    # Antigravity loads global AGENTS.md and GEMINI.md cumulatively and deduplicates by
    # resolved path; linking ~/.gemini/{AGENTS,GEMINI}.md to ~/.gemini/config/ covers both
    # CLI/App and IDE/extensions. Global skills are discovered only in ~/.gemini/config/skills.
    ".gemini/config/AGENTS.md".source = ./AGENTS.md;
    ".gemini/AGENTS.md".source =
      config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.gemini/config/AGENTS.md";
    ".gemini/config/GEMINI.md".source = ./antigravity/GEMINI.md;
    ".gemini/GEMINI.md".source =
      config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.gemini/config/GEMINI.md";

    ".codex/AGENTS.md".text = lib.mkAfter (builtins.readFile ./codex/AGENTS.md);
  }
  // lib.mapAttrs' (
    name: source: lib.nameValuePair ".gemini/config/skills/${name}" { inherit source; }
  ) config.lib.autonix.skills;

  # Antigravity keeps trust and interactive grants in this file too.
  home.activation.antigravitySettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs;
      format = "json";
      empty = "{}";
      path = "${config.home.homeDirectory}/.gemini/antigravity-cli/settings.json";
      staticSettings = ./antigravity/settings.json;
      mode = "600";
      applyModeToExisting = true;
      # Nothing asks for permission: drop local ask rules, keep local trust and deny rules.
      jqOperation = ''
        ($dynamic * $static)
        | .trustedWorkspaces = (($dynamic.trustedWorkspaces // []) + ${builtins.toJSON trustedFolders} | unique)
        | if .permissions then del(.permissions.ask) else . end
      '';
    }
  );

  # Antigravity has no headersHelper or env expansion for remote MCP headers, so inject
  # GITHUB_PAT from ~/.env into the generated base config at activation time (mode 0600,
  # atomic replace). Re-run `switch` after rotating GITHUB_PAT.
  home.activation.antigravityMcp = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${pkgs.python3}/bin/python3 ${renderAntigravityMcp} ${antigravityMcpBase} "$HOME/.env" "$HOME/.gemini/config/mcp_config.json"
  '';

  # miguel-only like the codex cask it drives.
  programs.claude-code.plugins.codex = "${inputs.codex-plugin-cc}/plugins/codex";

  # Official OVHcloud MCP hub, scoped to the domain section (zones, records, DNSSEC) for
  # external DNS. OAuth via /mcp, so no secret here. Left out of the permission allowlist:
  # the section also edits and orders domains, so every call prompts.
  programs.claude-code.mcpServers.ovh = {
    type = "http";
    url = "https://mcp.eu.ovhcloud.com/mcp/v1_domain";
  };

  # Local two-way voice via VoiceMode: STT on whisper.cpp below, TTS (Kokoro) on the
  # mlx-audio service VoiceMode installs (docs/adr/0003-local-voice-for-claude-code.md).
  # `voicemode`, not the launcher: the launcher bridges to a remote server when
  # VOICEMODE_MCP_URL is set.
  programs.claude-code.mcpServers.voicemode = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    type = "stdio";
    command = "${pkgs.uv}/bin/uvx";
    args = [
      "--from"
      "voice-mode==9.2.2"
      "voicemode"
    ];
    env = {
      VOICEMODE_TTS_BASE_URLS = "http://127.0.0.1:8890/v1";
      VOICEMODE_STT_BASE_URLS = "http://127.0.0.1:2022/v1";
      VOICEMODE_CONTROL_CHANNEL_ENABLED = "true";
    };
  };

  launchd.agents.whisper-server = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    config = {
      ProgramArguments = [
        "${pkgs.whisper-cpp}/bin/whisper-server"
        "--host"
        "127.0.0.1"
        "--port"
        "2022"
        "--model"
        "${pkgs.fetchurl {
          url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.en.bin";
          hash = "sha256-oDd5yG3zMjB19eeWyyzlAp8A7Ihp7uP9+4l6/jbG0AI=";
        }}"
        "--inference-path"
        "/v1/audio/transcriptions"
        "--convert"
      ];
      # --convert stages uploaded audio in the working directory (launchd's default is /);
      # ~/Library/Caches is user-only, unlike /tmp.
      WorkingDirectory = "${config.home.homeDirectory}/Library/Caches";
      EnvironmentVariables.PATH = "${pkgs.ffmpeg}/bin:/usr/bin:/bin";
      KeepAlive = true;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/whisper-server.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/whisper-server.log";
    };
  };

  # Weekly renewal of the 30-day mlzw agent credentials the MCP servers use (kubeconfig,
  # Argo CD and Grafana tokens), via mlzw-infra's script. Needs the LAN or VPN; a missed
  # run (asleep) runs on wake. Failures raise a notification so nothing expires unnoticed.
  # Each machine holds its own credentials, so the desktop renews its own (systemd timer below).
  launchd.agents.renew-agent-tokens = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    config = {
      ProgramArguments = [
        "${pkgs.writeShellScript "renew-agent-tokens" ''
          echo "== $(date)"
          if ! ${config.home.homeDirectory}/github.com/mlzw-dev/mlzw-infra/scripts/renew-agent-tokens.sh; then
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

  # The desktop's renewal of its own credentials. Its ssh and mlzw-admin steps wait for 1Password
  # approval on the desktop's screen, so a run with nobody there fails; tokens last 30 days, so a
  # later week or a manual start catches up. There is no notification centre in WSL: a failed run
  # is announced by every new interactive shell until a run succeeds.
  systemd.user.services.renew-agent-tokens = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Renew the mlzw agent credentials";
      # Skipped until the owner clones mlzw-infra and mints the first credentials (README).
      ConditionPathExists = "${config.home.homeDirectory}/github.com/mlzw-dev/mlzw-infra/scripts/renew-agent-tokens.sh";
    };
    Service = {
      Type = "oneshot";
      # The script bounds each of its four steps at 5 minutes; systemd's default is 90 s.
      TimeoutStartSec = "30min";
      ExecStart = "${config.home.homeDirectory}/github.com/mlzw-dev/mlzw-infra/scripts/renew-agent-tokens.sh";
      Environment = "PATH=/etc/profiles/per-user/miguel/bin:/run/current-system/sw/bin";
    };
  };
  systemd.user.timers.renew-agent-tokens = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Weekly renewal of the mlzw agent credentials";
    Timer = {
      OnCalendar = "Mon 09:00";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };

  # Workaround: Claude Code's /chrome setup refuses to run in WSL ("not supported in WSL"), so
  # Claude in Chrome can't be enabled by default there. The --chrome flag still works: it reaches
  # the Windows Chrome through the account's browser connection (ADR 0002). Interactive shells
  # only, and only with no arguments or options first: before a subcommand such as `logs` or
  # `attach`, --chrome breaks its dispatch. `claude "prompt"` therefore runs without it; telling a
  # prompt from a subcommand would need a list of subcommands, which go stale (some are unlisted).
  # Also the desktop's notices of a failed mlzw job (above and below).
  programs.zsh.initContent = lib.mkIf pkgs.stdenv.hostPlatform.isLinux ''
    if [[ -o interactive ]]; then
      for unit in renew-agent-tokens renovate-triage promote-dispatch; do
        if systemctl --user --quiet is-failed "$unit.service"; then
          print -u2 "mlzw $unit failed: journalctl --user -u $unit, then systemctl --user start $unit"
        fi
      done
      unset unit
    fi
    claude() {
      if (( $# == 0 )) || [[ $1 == -* ]]; then
        command claude --chrome "$@"
      else
        command claude "$@"
      fi
    }
  '';

  # Daily Renovate triage (mlzw-infra decisions/0021): headless Claude runs the repo's
  # /renovate-triage skill as the mlzw-agent App with read-only cluster access. Local, not a
  # cloud routine, because verifying a deploy needs the LAN-only cluster and Argo. A missed
  # run (asleep) runs on wake; failures raise a notification. It runs from its own clone at
  # origin/master, so the state of the working checkout (a branch, a detached HEAD) never blocks it.
  # Claude signs in with the long-lived `claude setup-token` token, which the owner keeps in the
  # login keychain (service claude-code-oauth-token); an interactive sign-in expires within weeks.
  # This is the fallback: the desktop runs it at 05:00 (below), and the skill's first step stops this
  # run when that one succeeded or is still going (mlzw-infra scripts/triage-run.sh).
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

  # The desktop's daily triage, the one that normally runs. As on the Mac, from its own clone; the
  # owner keeps both tokens in ~/.env (README), and only those lines reach the run. With an argument,
  # e.g. dry-run, the script passes it to the skill.
  systemd.user.services.renovate-triage = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "mlzw Renovate triage";
      # Skipped until the owner mints this machine's credentials (README).
      ConditionPathExists = "${config.home.homeDirectory}/.kube/agent.mlzw.config";
    };
    Service = {
      Type = "oneshot";
      # A run can watch a database roll until the next morning; a hung one must not outlive the next start.
      TimeoutStartSec = "23h 30min";
      ExecStart = pkgs.writeShellScript "renovate-triage" ''
        set -euo pipefail
        set -a
        source <(grep '^GRYPE_REGISTRY_AUTH_[A-Z]*=' "$HOME/.env")
        set +a
        CLAUDE_CODE_OAUTH_TOKEN="$(sed -n 's/^TRIAGE_CLAUDE_OAUTH_TOKEN=//p' "$HOME/.env")"
        [ -n "$CLAUDE_CODE_OAUTH_TOKEN" ] || { echo "no TRIAGE_CLAUDE_OAUTH_TOKEN in ~/.env" >&2; exit 1; }
        export CLAUDE_CODE_OAUTH_TOKEN
        dir="$HOME/.local/state/renovate-triage/mlzw-infra"
        [ -d "$dir/.git" ] || git clone -q https://github.com/mlzw-dev/mlzw-infra.git "$dir"
        cd "$dir"
        git fetch -q origin
        git checkout -q -f --detach origin/master
        git clean -qfd
        claude -p "/renovate-triage $*" --allowedTools "Bash Read Grep Glob Skill"
      '';
      Environment = "PATH=${pkgs.nodejs}/bin:/etc/profiles/per-user/miguel/bin:/run/current-system/sw/bin";
    };
  };
  systemd.user.timers.renovate-triage = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Daily mlzw Renovate triage";
    Timer = {
      OnCalendar = "05:00";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };

  # GitHub runs the capability repos' hourly auto-promote only every 4 to 6 hours, so the desktop
  # starts it every 10 minutes until the in-cluster dispatcher exists (mlzw-infra decisions/0068,
  # 2027-01-19 at the earliest); the workflow itself decides whether anything is promoted. Remove this then.
  systemd.user.services.promote-dispatch = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Start the mlzw repos' auto-promote";
      ConditionPathExists = "${config.home.homeDirectory}/github.com/mlzw-dev/mlzw-infra/scripts/agent-gh-token.sh";
    };
    Service = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "promote-dispatch" ''
        set -euo pipefail
        GH_TOKEN="$("$HOME/github.com/mlzw-dev/mlzw-infra/scripts/agent-gh-token.sh")"
        export GH_TOKEN
        failed=0
        for repo in communications database identity messaging minerva; do
          # A run waits while another is queued, so starts must not pile up behind busy runners.
          active="$(gh run list -R "mlzw-dev/mlzw-$repo" --workflow auto-promote.yaml \
            --json status --jq 'any(.[]; .status != "completed")')" || { failed=1; continue; }
          [ "$active" = false ] || continue
          gh workflow run auto-promote.yaml -R "mlzw-dev/mlzw-$repo" --ref master || failed=1
        done
        exit "$failed"
      '';
      Environment = "PATH=/etc/profiles/per-user/miguel/bin:/run/current-system/sw/bin";
    };
  };
  systemd.user.timers.promote-dispatch = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Start of the mlzw repos' auto-promote every 10 minutes";
    Timer.OnCalendar = "*:01/10";
    Install.WantedBy = [ "timers.target" ];
  };
}
