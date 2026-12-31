{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  # The checkout each rebuild tool reads by default: darwin-rebuild /etc/nix-darwin, nixos-rebuild /etc/nixos.
  repo = if pkgs.stdenv.hostPlatform.isDarwin then "/etc/nix-darwin" else "/etc/nixos";
  # Evals stay in the repo next to the skill but aren't deployed, matching
  # skill-creator's packaging (it drops a skill's root evals/ when shipping).
  skillSource =
    name:
    let
      dir = ./skills + "/${name}";
    in
    lib.fileset.toSource {
      root = dir;
      fileset = lib.fileset.difference dir (lib.fileset.maybeMissing (dir + "/evals"));
    };
  simpleCodeSkill = skillSource "simple-code";

  # Deployed on corporate machines too, so the build fails if a skill names a
  # personal-stack product; those choices live in that stack's decision records.
  stackNeutralSkill =
    name:
    pkgs.runCommand "${name}-skill" { } ''
      if ${lib.getExe pkgs.gnugrep} -rniwE 'mlzw|authentik|zitadel|jetstream|cnpg|k3s|leafcloud|cyso' ${skillSource name}; then
        echo "${name} names a personal-stack product (matches above)" >&2
        exit 1
      fi
      cp -r ${skillSource name} $out
    '';
  simpleArchitectureSkill = stackNeutralSkill "simple-architecture";
  simpleTestingSkill = stackNeutralSkill "simple-testing";

  # Official Argo CD MCP server (npm `argocd-mcp`), reachable on the LAN/VPN only. Reads
  # the token from ~/.env at startup, so no client config stores it and rotating is
  # re-running mlzw-infra's scripts/build-argocd-agent-token.sh plus a server restart.
  # Both wrappers are on PATH too, so Codex and Vibe configs reach them via
  # /etc/profiles/per-user/<user>/bin, a path that survives rebuilds.
  argocdMcp = pkgs.writeShellApplication {
    name = "argocd-mcp";
    runtimeInputs = [
      pkgs.gnugrep
      pkgs.coreutils
    ];
    text = ''
      ARGOCD_API_TOKEN="$(grep '^ARGOCD_API_TOKEN=' "$HOME/.env" | cut -d= -f2-)"
      export ARGOCD_API_TOKEN
      exec pnpx argocd-mcp@latest stdio
    '';
  };

  # Prints the GitHub MCP auth header from ~/.env when a client connects, so the PAT never
  # reaches the store or a config file. Claude's headersHelper and Codex's
  # http_headers_helper both take this JSON.
  githubMcpHeaders = pkgs.writeShellApplication {
    name = "github-mcp-headers";
    runtimeInputs = [
      pkgs.gnugrep
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      pat="$(grep '^GITHUB_PAT=' "$HOME/.env" | cut -d= -f2-)"
      jq -n --arg pat "$pat" '{Authorization: ("Bearer " + $pat)}'
    '';
  };

  profileBin = "${config.home.profileDirectory}/bin";
  githubMcpUrl = "https://api.githubcopilot.com/mcp";
  stdioMcpServers = {
    argocd = {
      command = "${profileBin}/argocd-mcp";
      env.ARGOCD_BASE_URL = "https://argocd.mlzw.dev";
    };
    kubernetes = {
      command = "${profileBin}/pnpx";
      args = [
        "kubernetes-mcp-server@latest"
        "--config"
        "${config.xdg.configHome}/kubernetes-mcp-server/config.toml"
      ];
    };
    # Official grafana/mcp-grafana for the mlzw LGTM stack. Read-only twice: the service
    # account is Viewer and --disable-write blocks writes client-side, because Grafana is
    # provisioned from git and an MCP write would be drift. The token file is minted by
    # the cluster repo's scripts/build-grafana-agent-token.sh. uvx resolves through the
    # programs.uv index above.
    grafana = {
      command = "${profileBin}/uvx";
      args = [
        "mcp-grafana"
        "-t"
        "stdio"
        "--disable-write"
      ];
      env = {
        GRAFANA_URL = "https://grafana.mlzw.dev";
        GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE = "${config.xdg.configHome}/mcp/grafana-agent-ops-token";
      };
    };
  };
in
{
  imports = [ ./agent-run ];

  lib.autonix = {
    inherit repo githubMcpUrl stdioMcpServers;
    # Folders every agent trusts without asking, on top of each machine's own trust list.
    trustedFolders = [
      config.home.homeDirectory
      "/etc/nixos"
      "/etc/nix-darwin"
      "/private/etc/nix-darwin"
    ];
    skills = {
      simple-code = simpleCodeSkill;
      simple-architecture = simpleArchitectureSkill;
      simple-testing = simpleTestingSkill;
    };
  };

  home.stateVersion = "25.05";

  programs.home-manager.enable = true;

  # Use ~/.config, ~/.local/share, ~/.cache instead of ~/Library paths for tools
  # that honor XDG on macOS (pnpm, k9s, helm) and the HM modules keyed on it.
  xdg.enable = true;

  # Includes the GNU/Linux userland so the CLI behaves as on Linux; README.md
  # lists the macOS-native tools kept instead and why.
  home.packages =
    with pkgs;
    [
      argocdMcp
      githubMcpHeaders
      ansible
      argo-workflows
      argocd
      awscli2
      bashInteractive
      bc
      bruno
      bruno-cli
      bzip2
      cargo
      clippy
      coreutils
      curl
      delve
      deno
      diffutils
      dnsutils
      ed
      ffmpeg
      file
      findutils
      flock
      gawk
      gettext
      gh
      gnugrep
      gnum4
      gnumake
      gnupatch
      gnupg
      gnused
      gnutar
      golangci-lint
      google-cloud-sdk
      gopls
      gradle
      gzip
      inetutils
      jdk
      k9s
      kind
      kubectl
      kubelogin
      kubernetes-helm
      less
      lsof
      maven
      mtr
      ncurses
      neovim
      nixd
      nixfmt
      nixfmt-tree
      nodejs_24
      openssl
      openstackclient
      perl
      pnpm
      podman
      procps
      pyright
      python3
      ripgrep
      rsync
      rust-analyzer
      rustc
      rustfmt
      shellcheck
      skaffold
      texliveFull
      time
      tmux
      tree
      typescript-language-server
      unzip
      util-linux
      wget
      which
      xz
      yq
      zip
      zstd
      # Scripts rather than aliases so non-interactive shells (agents, Claude's `!`) and
      # child processes have them too.
      (writeShellScriptBin "switch" (
        if pkgs.stdenv.hostPlatform.isDarwin then
          ''exec sudo darwin-rebuild switch "$@"''
        else
          ''
            # Without --flake, nixos-rebuild builds /etc/nixos; before install.ps1 moves the checkout
            # there, that is the image's configuration.nix.
            set -e
            [ -e /etc/nixos/flake.nix ] || { echo "switch: /etc/nixos holds no flake; rerun install.ps1 to move the checkout there" >&2; exit 1; }
            nixos-rebuild switch --sudo "$@"
            # With arguments it may be a dry run, or a build for another host.
            [ $# -eq 0 ] || exit 0
            switch-windows || { echo "switch: NixOS is switched, but Windows is not; run switch-windows again" >&2; exit 1; }
          ''
      ))
    ]
    # The podman machine stays off until needed; agents stop it when done. NixOS runs docker natively.
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      (lib.hiPrio (
        writeShellScriptBin "podman" ''
          podman=${lib.getExe pkgs.podman}
          case "''${1-}" in
            "" | machine | help | version | --help | --version | -v) ;;
            *)
              if [ "$("$podman" machine inspect --format '{{.State}}' 2>/dev/null)" = stopped ]; then
                "$podman" machine start >&2
              fi
              ;;
          esac
          exec "$podman" "$@"
        ''
      ))
      (writeShellScriptBin "docker" ''
        exec podman "$@"
      '')
    ];

  home.sessionVariables = {
    # macOS reports en_US@rg=nlzzzz, which maps to no POSIX locale, so shells
    # fall back to the non-UTF-8 C locale locally and over ssh (LANG/LC_* are
    # forwarded). Pin a valid UTF-8 locale instead.
    LANG = "en_US.UTF-8";
    EDITOR = "nvim";
    PNPM_HOME = "${config.xdg.dataHome}/pnpm";
  }
  // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    HOMEBREW_ACCEPT_EULA = "Y";
    SSH_SK_PROVIDER = "/usr/lib/ssh-keychain.dylib";
  };

  # pnpm's bin dir precedes nix's so its project-aware `node` shim wins: it runs
  # the Node.js a project pins (devEngines.runtime), else the global one below.
  home.sessionPath = [
    "$HOME/.local/bin"
    "${config.xdg.dataHome}/pnpm/bin"
  ];

  home.shell.enableShellIntegration = true;

  home.shellAliases = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    createcacerts = "security export -t certs -k /System/Library/Keychains/SystemCertificates.keychain -p > \"/usr/local/share/ca-certificates/cacerts.crt\" && security export -t certs -k /Library/Keychains/System.keychain -p >> \"/usr/local/share/ca-certificates/cacerts.crt\"";
  };

  programs = {
    # In login bash with an inherited PATH (e.g. an agent spawning `bash -l`),
    # macOS /etc/profile runs path_helper, which moves the system dirs ahead of
    # nix so BSD sed/grep/find shadow the GNU ones. Move them back behind the
    # inherited entries.
    bash = {
      enable = true;
      profileExtra = ''
        if [ -x /usr/libexec/path_helper ]; then
          __sys=$(eval "$(PATH=''' /usr/libexec/path_helper -s)"; printf %s "$PATH")
          __rest=''' __tail=''' __ifs=$IFS
          IFS=:
          for __d in $PATH; do
            case ":$__sys:" in
              *":$__d:"*) __tail="''${__tail:+$__tail:}$__d" ;;
              *) __rest="''${__rest:+$__rest:}$__d" ;;
            esac
          done
          IFS=$__ifs
          PATH="$__rest''${__tail:+:$__tail}"
          unset __sys __rest __tail __d __ifs
        fi
      '';
    };

    zsh = {
      enable = true;
      enableCompletion = true;
      # Keep dotfiles in ~ (pre-26.05 default); an XDG dotDir needs ZDOTDIR set before ~/.zshenv is read.
      dotDir = config.home.homeDirectory;

      # Pass unmatched globs through literally, as bash does, instead of aborting
      # with "no matches found". In .zshenv so agents' `zsh -c` commands get it too.
      envExtra = ''
        setopt NO_NOMATCH
      '';

      syntaxHighlighting = {
        enable = true;
      };

      autosuggestion = {
        enable = true;
      };

      # Removed initExtra, replaced with ordered initContent below

      initContent =
        let
          zshEarlyInit = lib.mkOrder 500 ''
            [[ ! $(command -v nix) && -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]] && source '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
            [[ -f "$HOME/.env" ]] && set -a && source "$HOME/.env" && set +a
          '';
          zshGeneralConfig = lib.mkOrder 1000 ''
            export PROMPT='%n %1~ ? %? %% '

            HISTTIMEFORMAT="%Y-%m-%d %H:%M:%S "
            HISTSIZE=1000000
            SAVEHIST=1000000
            setopt APPEND_HISTORY
            setopt INC_APPEND_HISTORY
            setopt HIST_IGNORE_DUPS

            zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'

            ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
              if sock=$(podman machine inspect --format '{{ .ConnectionInfo.PodmanSocket.Path }}' 2>/dev/null); then
                export DOCKER_HOST="unix://$sock"
              fi
              unset sock
            ''}
            export KUBECONFIG="''${HOME}/.kube/config:''${HOME}/.kube/agent.mlzw.config"
          '';
          zshFunctions = lib.mkOrder 1000 ''
            # git-clone wrapper: derive local path from URL
            #   https://user@host/org/_git/repo  →  ~/host/org/repo
            #   https://host/org/repo.git        →  ~/host/org/repo
            function git() {
              [[ "$1" == "clone" ]] || { command git "$@"; return; }

              local url="" found=0
              for arg in "''${@:2}"; do
                case "$arg" in
                  -*) ;;
                  *://*)
                    url="$arg"
                    found=1
                    ;;
                  *)
                    # non-flag arg after URL = explicit target dir; pass through
                    (( found )) && { command git "$@"; return; }
                    ;;
                esac
              done

              [[ -z "$url" ]] && { command git "$@"; return; }

              local target="''${url#*://}"
              target="''${target#*@}"
              [[ "$target" == *"/_git/"* ]] && target="''${target%%/_git/*}/''${target#*/_git/}"
              target="''${target%.git}"
              target="$HOME/$target"

              mkdir -p "''${target:h}"
              command git clone "''${@:2}" "$target"
            }
          '';
        in
        lib.mkMerge [
          zshEarlyInit
          zshGeneralConfig
          zshFunctions
        ];
    };

    fzf = {
      enable = true;
      defaultCommand = "fd --hidden --exclude .git";
      fileWidget = {
        command = "fd --hidden --exclude .git --type file";
        options = [
          "--preview='bat --color=always {}'"
        ];
      };
    };

    # The nn-pypi corporate index lives in AS33AI.nix, not here -- it's
    # corporate-only infra (artifactory.insim.biz doesn't resolve off the
    # corporate VPN), and defaulting it here broke `uvx mcp-grafana` for the
    # personal miguel profile: that tool needs to resolve exactly when on the
    # homelab network, which is precisely when the corporate index is
    # unreachable. The personal profile gets uv's plain public-PyPI default.
    uv = {
      enable = true;
      settings = {
        python-downloads = "never";
        python-preference = "only-system";
      };
    };

    zoxide.enable = true;
    fd.enable = true;

    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };
    bat.enable = true;
    jq.enable = true;
    go.enable = true;

    ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings."*" = {
        AddKeysToAgent = "yes";
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        SecurityKeyProvider = "/usr/lib/ssh-keychain.dylib";
      };
    };

    git = {
      enable = true;
      ignores = [
        ".DS_Store"
        ".direnv/"
        ".claude/worktrees/"
        ".gemini/worktrees/"
      ];
      settings = {
        # NixOS-WSL has no keyring for git-credential-manager; gh keeps a per-machine token.
        credential.helper = [
          ""
          (if pkgs.stdenv.hostPlatform.isDarwin then "manager" else "!gh auth git-credential")
        ];
        credential.useHttpPath = true;
        credential.gitHubAuthModes = "browser";
        init.defaultBranch = "master";
        push.autoSetupRemote = true;
        user = {
          name = "Miguel Lo-A-Foe";
        };
      };
    };

    # VS Code runs on the Mac and reaches the NixOS desktop over Remote-SSH.
    vscode = {
      enable = pkgs.stdenv.hostPlatform.isDarwin;
      package = null;

      profiles = {
        default = {
          mutableUserSettings = true;

          userSettings = {
            "chat.permissions.default" = "autoApprove";
            # Copilot gets AGENTS.md via ~/.copilot; Claude's instructions, rules and agents
            # reference Claude Code-only tools. Skills stay shared.
            "chat.useClaudeMdFile" = false;
            "chat.instructionsFilesLocations" = {
              ".claude/rules" = false;
              "~/.claude/rules" = false;
            };
            "chat.agentFilesLocations" = {
              ".claude/agents" = false;
              "~/.claude/agents" = false;
            };
            "cSpell.dictionaries" = [
              "aws"
              "google"
            ];
            "cSpell.language" = "en-GB,nl";
            "diffEditor.maxComputationTime" = 0;
            "editor.defaultFormatter" = "esbenp.prettier-vscode";
            "editor.formatOnSave" = true;
            "editor.insertSpaces" = true;
            "editor.minimap.enabled" = false;
            "editor.multiCursorLimit" = 100000;
            "editor.stickyScroll.defaultModel" = "foldingProviderModel";
            "editor.stickyScroll.enabled" = true;
            "editor.tabSize" = 2;
            "eslint.useFlatConfig" = true;
            "files.encoding" = "utf8";
            "files.eol" = "\n";
            "files.insertFinalNewLine" = true;
            "files.trimFinalNewLines" = true;
            "files.trimTrailingWhitespace" = true;
            "git.autofetch" = "all";
            "git.confirmSync" = false;
            "git.replaceTagsWhenPull" = true;
            "gitlens.plusFeatures.enabled" = false;
            "nix.enableLanguageServer" = true;
            "nix.serverPath" = "nixd";
            "npm.packageManager" = "pnpm";
            "redhat.telemetry.enabled" = false;
            "search.exclude" = {
              "/result" = true;
            };
            "security.workspace.trust.untrustedFiles" = "open";
            "terminal.external.osxExec" = "Ghostty.app";
            # What `claude /terminal-setup` would set (keybindings.json is a read-only
            # nix symlink, so it must live here): no GPU rendering (garbled-text fix)
            # and calmer wheel scrolling for Claude Code's fullscreen TUI.
            "terminal.integrated.gpuAcceleration" = "off";
            "terminal.integrated.mouseWheelScrollSensitivity" = 3;
            "terminal.integrated.suggest.enabled" = false;
            "typescript.enablePromptUseWorkspaceTsdk" = true;
            "typescript.tsserver.log" = "off";
            "window.autoDetectColorScheme" = true;
            "window.confirmBeforeClose" = "keyboardOnly";
            "window.restoreWindows" = "none";
            "workbench.colorTheme" = "GitHub Light Default";
            "workbench.preferredDarkColorTheme" = "GitHub Dark Default";
            "workbench.preferredLightColorTheme" = "GitHub Light Default";
            "workbench.sideBar.location" = "right";
            "[go]" = {
              "editor.defaultFormatter" = "golang.go";
              "editor.codeActionsOnSave" = {
                "source.organizeImports" = "explicit";
              };
            };
            "[xml]"."editor.defaultFormatter" = "redhat.vscode-xml";
            "[nix]"."editor.defaultFormatter" = "jnoortheen.nix-ide";
          };

          extensions = with pkgs.vscode-marketplace; [
            davidanson.vscode-markdownlint
            dbaeumer.vscode-eslint
            eamodio.gitlens
            editorconfig.editorconfig
            esbenp.prettier-vscode
            github.github-vscode-theme
            golang.go
            humao.rest-client
            jnoortheen.nix-ide
            mechatroner.rainbow-csv
            mikestead.dotenv
            ms-azuretools.vscode-containers
            ms-playwright.playwright
            redhat.vscode-xml
            streetsidesoftware.code-spell-checker
            streetsidesoftware.code-spell-checker-british-english
            streetsidesoftware.code-spell-checker-british-english-ise
            streetsidesoftware.code-spell-checker-dutch
            timonwong.shellcheck
            typespec.typespec-vscode
            vscjava.vscode-gradle
            vscjava.vscode-java-pack
            vstirbu.vscode-mermaid-preview
          ];

          keybindings = [
            {
              key = "shift+cmd+c";
              command = "-workbench.action.terminal.openNativeConsole";
              when = "!terminalFocus";
            }
            {
              key = "shift+cmd+c";
              command = "git.checkout";
            }
            {
              key = "ctrl+tab";
              command = "-workbench.action.quickOpenNavigateNextInEditorPicker";
            }
            {
              key = "ctrl+tab";
              command = "workbench.action.focusNextGroup";
            }
            {
              key = "ctrl+shift+tab";
              command = "-workbench.action.quickOpenNavigatePreviousInEditorPicker";
            }
            {
              key = "ctrl+shift+tab";
              command = "workbench.action.focusPreviousGroup";
            }
            # Shift+Enter = newline in Claude Code, as `claude /terminal-setup`
            # would install it (ESC+CR; nix has no \x escape, hence fromJSON).
            {
              key = "shift+enter";
              command = "workbench.action.terminal.sendSequence";
              args.text = builtins.fromJSON ''"\u001b\r"'';
              when = "terminalFocus";
            }
          ];

          globalSnippets = {
            generate-uuid = {
              prefix = [
                "uuid"
              ];
              body = [
                "\${UUID}"
              ];
              description = "Generate a version 4 UUID";
            };

            unix-timestamp = {
              prefix = [
                "unix"
              ];
              body = [
                "\${CURRENT_SECONDS_UNIX}"
              ];
              description = "The number of seconds since the Unix epoch";
            };

            iso8601-timestamp = {
              prefix = [
                "iso8601"
              ];
              body = [
                "\${CURRENT_YEAR}-\${CURRENT_MONTH}-\${CURRENT_DATE}T\${CURRENT_HOUR}:\${CURRENT_MINUTE}:\${CURRENT_SECOND}\${CURRENT_TIMEZONE_OFFSET}"
              ];
              description = "Current time expressed as ISO 8601 timestamp";
            };
          };
        };
      };
    };
  };

  home.file = {
    # Canonical global rules for agents
    "AGENTS.md".source = ./AGENTS.md;
    # Progressive-disclosure detail files linked from AGENTS.md
    ".config/agents".source = ./agents;
    # Shared skills: ~/.claude/skills (Claude, Copilot) and ~/.agents/skills (Codex, Gemini/Vibe).
    # Link per skill - ~/.claude/skills also holds claude.ai's synced/ folder.
    # Antigravity's ~/.gemini/config/skills links live in home/miguel.nix.
    ".claude/skills/simple-code".source = simpleCodeSkill;
    ".agents/skills/simple-code".source = simpleCodeSkill;
    ".claude/skills/simple-architecture".source = simpleArchitectureSkill;
    ".agents/skills/simple-architecture".source = simpleArchitectureSkill;
    ".claude/skills/simple-testing".source = simpleTestingSkill;
    ".agents/skills/simple-testing".source = simpleTestingSkill;

    ".claude/CLAUDE.md".source = ./claude/CLAUDE.md;
    ".claude/agents/code-reviewer.md".source = ./claude/agents/code-reviewer.md;
    ".codex/AGENTS.md".text = builtins.readFile ./AGENTS.md;

    ".claude/statusline.sh".source =
      config.lib.file.mkOutOfStoreSymlink "${repo}/home/claude/statusline.sh";
    ".claude/codex-broker-gc.sh".source =
      config.lib.file.mkOutOfStoreSymlink "${repo}/home/claude/codex-broker-gc.sh";
  };

  # Copilot (corporate only: no personal subscription) runs without permission prompts and
  # trusts the shared folders.
  programs.github-copilot-cli = {
    enable = lib.elem "copilot" config.autonix.agents;
    package = null;
    mutableSettings = true;
    context = builtins.readFile ./AGENTS.md + "\n" + builtins.readFile ./copilot/AGENTS.md;
    settings.defaultPermissionMode = "allow-all";
    inherit (config.lib.autonix) trustedFolders;
  };

  # Matches the Ghostty settings in miguel.nix where Terminal.app can.
  targets.darwin.defaults = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    "com.apple.Terminal" = {
      "Default Window Settings" = "GitHub Dark Default";
      "Startup Window Settings" = "GitHub Dark Default";
      NSUserKeyEquivalents = {
        "Show Previous Tab" = "@~←";
        "Show Next Tab" = "@~→";
      };
    };
  };

  # Profiles are entries of one "Window Settings" dictionary: -dict-add keeps
  # the others, which targets.darwin.defaults would replace.
  home.activation.terminalProfiles = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    let
      profile =
        name: hash:
        pkgs.runCommand "terminal-profile.plist"
          {
            nativeBuildInputs = [ pkgs.python3 ];
            src = pkgs.fetchurl {
              name = "theme.terminal";
              url = "https://raw.githubusercontent.com/mbadolato/iTerm2-Color-Schemes/76947939522a9f595f907b032e9afc0f9ccdd3d1/terminal/${
                lib.replaceStrings [ " " ] [ "%20" ] name
              }.terminal";
              inherit hash;
            };
          }
          ''
            python3 - <<'EOF'
            import os, plistlib
            with open(os.environ["src"], "rb") as f:
                profile = plistlib.load(f)
            # Same color as the text, which Terminal does not invert when selected.
            del profile["SelectionColor"]
            profile["useOptionAsMetaKey"] = True
            # Claude Code only rings the bell when it is inaudible; bounce the Dock icon.
            profile["Bell"] = False
            profile["BellBounce"] = True
            with open(os.environ["out"], "wb") as f:
                plistlib.dump(profile, f)
            EOF
          '';
    in
    lib.hm.dag.entryBetween [ "setDarwinDefaults" ] [ "writeBoundary" ] (
      lib.concatStrings (
        lib.mapAttrsToList
          (name: hash: ''
            run /usr/bin/defaults write com.apple.Terminal "Window Settings" -dict-add "${name}" "$(<${profile name hash})"
          '')
          {
            "GitHub Light Default" = "sha256-016dB9ZWXFjiznu7S4cLbEyw/4F7lS3ueBpwQfOsw1Q=";
            "GitHub Dark Default" = "sha256-Li90/VkSqG8fBVkr0oY23hiZPIcP9S+rtWbBgs3w600=";
          }
      )
    )
  );

  # Claude keeps folder trust in ~/.claude.json, next to its other local state.
  home.activation.claudeTrust = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs;
      format = "json";
      empty = "{}";
      path = "${config.home.homeDirectory}/.claude.json";
      staticSettings = (pkgs.formats.json { }).generate "claude-trust.json" {
        projects = lib.genAttrs config.lib.autonix.trustedFolders (_: {
          hasTrustDialogAccepted = true;
        });
      };
      mode = "600";
      applyModeToExisting = true;
      jqOperation = "$dynamic * $static";
    }
  );

  # Global virtual store: worktree node_modules become symlinks into one shared
  # store, so parallel agent worktrees install near-instantly.
  xdg.configFile."pnpm/config.yaml".text = ''
    virtualStoreType: global
  '';

  # Global Node.js behind pnpm's `node` shim, pinned to the nixpkgs nodejs_24
  # version so it matches the nix node that non-shell contexts still use.
  # Activation has no session vars, so pass pnpm's dirs explicitly.
  home.activation.pnpmNode = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    (
      export PNPM_HOME="${config.home.sessionVariables.PNPM_HOME}"
      export PATH="$PNPM_HOME/bin:$PATH"
      export XDG_CONFIG_HOME="${config.xdg.configHome}"
      export XDG_DATA_HOME="${config.xdg.dataHome}"
      export XDG_STATE_HOME="${config.xdg.stateHome}"
      export XDG_CACHE_HOME="${config.xdg.cacheHome}"
      cd "$HOME"

      pnpm_min=12.16.0
      pnpm_version=${pkgs.pnpm.version}
      if [[ -x "$PNPM_HOME/bin/pnpm" ]]; then
        pnpm_version=$(PNPM_CONFIG_PM_ON_FAIL=ignore "$PNPM_HOME/bin/pnpm" --version) || pnpm_version=
      fi
      if ! [[ "$pnpm_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
         ! printf '%s\n' "$pnpm_min" "$pnpm_version" | ${pkgs.coreutils}/bin/sort -VC; then
        CI=true PNPM_CONFIG_PM_ON_FAIL=ignore run ${lib.getExe pkgs.pnpm} self-update ">=$pnpm_min <13" </dev/null \
          || warnEcho "pnpm: could not update to $pnpm_min or newer; check registry access and credentials"
      fi

      run ${lib.getExe pkgs.pnpm} runtime set node ${pkgs.nodejs_24.version} -g </dev/null \
        || warnEcho "pnpm: could not install global Node.js ${pkgs.nodejs_24.version}"
    )
  '';

  # kubernetes-mcp-server 0.0.68 dropped its CLI flags for a TOML config. Read-only, pinned
  # to the agent kubeconfig's current context. That kubeconfig holds a revocable agent-ops
  # token minted by mlzw-cluster's scripts/build-agent-kubeconfig.sh and is deliberately
  # not nix-managed. Real changes stay on the GitOps path (PR -> Argo).
  xdg.configFile."kubernetes-mcp-server/config.toml".source =
    (pkgs.formats.toml { }).generate "kubernetes-mcp-server.toml"
      {
        read_only = true;
        kubeconfig = "${config.home.homeDirectory}/.kube/agent.mlzw.config";
        cluster_provider_strategy = "disabled";
        # Prints the kubeconfig, token included, into the transcript.
        disabled_tools = [ "configuration_view" ];
      };

  # Claude Code plugins, linked into ~/.claude/skills as personal plugins and pinned by the
  # flake inputs. package = null: claude comes from brew, or llm-agents on NixOS. The official
  # *-lsp plugins only carry LSP config in their marketplace entry, so it's declared via lspServers instead;
  # the servers themselves come from home.packages above. mcpServers and lspServers ship
  # as the generated `hm` plugin, so MCP tools are named mcp__plugin_hm_<server>__*.
  # mcpServers land in the world-readable nix store: no secrets, only paths to them.
  programs.claude-code = {
    enable = true;
    package = null;
    # Claude writes /model, /config and permission changes here; keep them local to the host.
    mutableSettings = true;
    settings = lib.importJSON ./claude/settings.json;
    plugins = lib.genAttrs [
      "frontend-design"
      "claude-md-management"
      "hookify"
      "security-guidance"
      "claude-code-setup"
    ] (name: "${inputs.claude-plugins-official}/plugins/${name}");
    mcpServers = stdioMcpServers // {
      github = {
        type = "http";
        url = githubMcpUrl;
        headersHelper = lib.getExe githubMcpHeaders;
      };
    };
    lspServers = {
      gopls = {
        command = "gopls";
        extensionToLanguage.".go" = "go";
      };
      typescript = {
        command = "typescript-language-server";
        args = [ "--stdio" ];
        extensionToLanguage = {
          ".ts" = "typescript";
          ".tsx" = "typescriptreact";
          ".js" = "javascript";
          ".jsx" = "javascriptreact";
          ".mts" = "typescript";
          ".cts" = "typescript";
          ".mjs" = "javascript";
          ".cjs" = "javascript";
        };
      };
      pyright = {
        command = "pyright-langserver";
        args = [ "--stdio" ];
        extensionToLanguage = {
          ".py" = "python";
          ".pyi" = "python";
        };
      };
      rust-analyzer = {
        command = "rust-analyzer";
        extensionToLanguage.".rs" = "rust";
      };
    };
  };
}
