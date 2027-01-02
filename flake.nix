{
  description = "Miguel's nix-darwin system flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    mac-app-util.url = "github:hraban/mac-app-util";
    nix-vscode-extensions.url = "github:nix-community/nix-vscode-extensions";
    nixos-wsl.url = "github:nix-community/NixOS-WSL/main";
    nixos-wsl.inputs.nixpkgs.follows = "nixpkgs";
    # Agent CLIs for NixOS, refreshed daily like the casks on darwin. Not following our
    # nixpkgs keeps its binary cache (nixos/common.nix) hitting.
    llm-agents.url = "github:numtide/llm-agents.nix";
    nix-homebrew.url = "github:zhaofengli-wip/nix-homebrew";
    nix-homebrew.inputs.brew-src.url = "github:Homebrew/brew/7.0.15";
    nix-homebrew.inputs.brew-src.flake = false;
    homebrew-core.url = "github:homebrew/homebrew-core";
    homebrew-core.flake = false;
    homebrew-cask.url = "github:homebrew/homebrew-cask";
    homebrew-cask.flake = false;
    homebrew-bundle.url = "github:homebrew/homebrew-bundle";
    homebrew-bundle.flake = false;
    homebrew-foundrylocal.url = "github:microsoft/homebrew-foundrylocal";
    homebrew-foundrylocal.flake = false;
    homebrew-mssql.url = "github:microsoft/homebrew-mssql-release";
    homebrew-mssql.flake = false;
    homebrew-betterdisplay.url = "github:waydabber/homebrew-betterdisplay";
    homebrew-betterdisplay.flake = false;
    codex-plugin-cc.url = "github:openai/codex-plugin-cc";
    codex-plugin-cc.flake = false;
    claude-plugins-official.url = "github:anthropics/claude-plugins-official";
    claude-plugins-official.flake = false;
  };

  outputs =
    inputs@{
      self,
      nix-darwin,
      nixpkgs,
      home-manager,
      mac-app-util,
      nix-homebrew,
      homebrew-core,
      homebrew-cask,
      homebrew-bundle,
      homebrew-foundrylocal,
      homebrew-mssql,
      homebrew-betterdisplay,
      nix-vscode-extensions,
      nixos-wsl,
      llm-agents,
      codex-plugin-cc,
      claude-plugins-official,
    }:
    {
      # Build darwin flake using:
      # $ darwin-rebuild build --flake .
      darwinConfigurations = {
        "Miguels-MacBook-Air" = nix-darwin.lib.darwinSystem {
          modules = [
            ./darwin/miguel.nix
            mac-app-util.darwinModules.default
            home-manager.darwinModules.home-manager
            {
              nixpkgs.overlays = [
                inputs.nix-vscode-extensions.overlays.default
              ];
            }
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.miguel = import ./home/miguel.nix;
              home-manager.extraSpecialArgs = { inherit inputs; };
              home-manager.sharedModules = [
                mac-app-util.homeManagerModules.default
              ];
            }
            nix-homebrew.darwinModules.nix-homebrew
            {
              nix-homebrew = {
                user = "miguel";
                enable = true;
                enableRosetta = false;
                mutableTaps = false;

                taps = {
                  "homebrew/homebrew-core" = homebrew-core;
                  "homebrew/homebrew-cask" = homebrew-cask;
                  "homebrew/homebrew-bundle" = homebrew-bundle;
                  "microsoft/homebrew-foundrylocal" = homebrew-foundrylocal;
                  "microsoft/homebrew-mssql-release" = homebrew-mssql;
                  "waydabber/homebrew-betterdisplay" = homebrew-betterdisplay;
                };
              };
            }
          ];
          specialArgs = { inherit inputs; };
        };
        "MPCE-MBP-HKDC2N1VJ4" = nix-darwin.lib.darwinSystem {
          modules = [
            ./darwin/AS33AI.nix
            mac-app-util.darwinModules.default
            home-manager.darwinModules.home-manager
            {
              nixpkgs.overlays = [
                inputs.nix-vscode-extensions.overlays.default
              ];
            }
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.AS33AI = import ./home/AS33AI.nix;
              home-manager.extraSpecialArgs = { inherit inputs; };
              home-manager.sharedModules = [
                mac-app-util.homeManagerModules.default
              ];
            }
            nix-homebrew.darwinModules.nix-homebrew
            {
              nix-homebrew = {
                user = "AS33AI";
                enable = true;
                enableRosetta = false;
                mutableTaps = false;

                taps = {
                  "homebrew/homebrew-core" = homebrew-core;
                  "homebrew/homebrew-cask" = homebrew-cask;
                  "homebrew/homebrew-bundle" = homebrew-bundle;
                  "microsoft/homebrew-mssql-release" = homebrew-mssql;
                  "waydabber/homebrew-betterdisplay" = homebrew-betterdisplay;
                };
              };
            }
          ];
          specialArgs = { inherit inputs; };
        };
      };

      nixosConfigurations = {
        # Windows desktop running NixOS-WSL; install.ps1 bootstraps it.
        "Miguels-Desktop" = nixpkgs.lib.nixosSystem {
          modules = [
            ./nixos/miguel.nix
            nixos-wsl.nixosModules.default
            home-manager.nixosModules.home-manager
            {
              networking.hostName = "Miguels-Desktop";
              nixpkgs.overlays = [
                inputs.nix-vscode-extensions.overlays.default
              ];
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.miguel = {
                imports = [
                  ./home/miguel.nix
                  ./home/windows.nix
                ];
              };
              home-manager.extraSpecialArgs = { inherit inputs; };
            }
          ];
          specialArgs = { inherit inputs; };
        };
      };

      # The versions windows/update-lock.sh pins for the Windows side of Miguels-Desktop.
      lib.windowsTools = import ./windows/tools.nix {
        agents = llm-agents.packages.x86_64-linux;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
      };

      # `nix flake check` builds every host of the runner's system, so CI needs no host list.
      checks.aarch64-darwin = nixpkgs.lib.mapAttrs (
        _: host: host.config.system.build.toplevel
      ) self.darwinConfigurations;
      checks.x86_64-linux =
        nixpkgs.lib.mapAttrs (_: host: host.config.system.build.toplevel) self.nixosConfigurations
        // {
          mcp-servers =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              miguel = self.nixosConfigurations.Miguels-Desktop.config.home-manager.users.miguel;
              inherit (miguel) home;
              # Copilot is corporate-only; test its merges on this host with Copilot enabled.
              copilotHome =
                (self.nixosConfigurations.Miguels-Desktop.extendModules {
                  modules = [ { home-manager.users.miguel.autonix.agents = nixpkgs.lib.mkForce [ "copilot" ]; } ];
                }).config.home-manager.users.miguel.home;
              claude = builtins.removeAttrs miguel.programs.claude-code.mcpServers [ "ovh" ];
              vibe = builtins.fromTOML (builtins.readFile ./home/vibe/config.toml);

              # Run the Home Manager merges against a disposable home.
              activate = action: builtins.replaceStrings [ home.homeDirectory ] [ "." ] action.data;
            in
            pkgs.runCommand "codex-test"
              {
                nativeBuildInputs = [
                  llm-agents.packages.x86_64-linux.codex
                  pkgs.jq
                  pkgs.jaq
                ];
              }
              ''
                set -o pipefail
                export HOME="$PWD" CODEX_HOME="$PWD/.codex"
                mkdir -p "$CODEX_HOME" .vibe .claude
                echo '{"effortLevel": "old-effort", "model": "local-model"}' > .claude/settings.json
                echo 'model = "old-model"' > "$CODEX_HOME/config.toml"
                echo 'tui.screen_reader_detection_done = true' >> "$CODEX_HOME/config.toml"
                echo 'active_model = "old-model"' > .vibe/config.toml
                echo 'applied_migrations = ["local-migration"]' >> .vibe/config.toml
                echo 'tools.bash.allowlist_extra = ["local"]' >> .vibe/config.toml
                ${activate home.activation.codexMutableSettings}
                ${activate home.activation.vibeSettings}
                ${activate home.activation.claudeCodeSettings}
                jaq -e --arg effort ${nixpkgs.lib.escapeShellArg miguel.programs.claude-code.settings.effortLevel} \
                  '.effortLevel == $effort and .model == "local-model"' .claude/settings.json
                jaq --from toml -e --arg model ${nixpkgs.lib.escapeShellArg miguel.programs.codex.settings.model} \
                  '.model == $model and .tui.screen_reader_detection_done
                    and .approval_policy == "never" and .sandbox_mode == "danger-full-access"
                    and .projects["/etc/nixos"].trust_level == "trusted"' "$CODEX_HOME/config.toml"
                jaq --from toml -e --arg model ${nixpkgs.lib.escapeShellArg vibe.active_model} \
                  '.active_model == $model and .tools.bash.allowlist_extra == ["local"]
                    and .default_approval_policy == "auto-approve"
                    and (.applied_migrations | index("local-migration") != null)' .vibe/config.toml
                printf 'trusted = ["/local"]\nuntrusted = ["/bad", "/etc/nixos"]\n' > .vibe/trusted_folders.toml
                ${activate home.activation.vibeTrust}
                test "$(stat -c %a .vibe/trusted_folders.toml)" = 600
                jaq --from toml -e '(.trusted | index("/local") != null and index("/etc/nixos") != null)
                  and .untrusted == ["/bad"]' .vibe/trusted_folders.toml
                mkdir -p .copilot
                printf '// managed by Copilot\n{"trustedFolders": ["/local"], "model": "local",}\n' > .copilot/config.json
                echo '{"theme": "dark"}' > .copilot/settings.json
                echo '{"projects": {"/local": {"allowedTools": ["x"]}}, "numStartups": 3}' > .claude.json
                ${activate copilotHome.activation.githubCopilotCliSettings}
                ${activate copilotHome.activation.githubCopilotCliTrustedFolders}
                ${
                  assert !(home.activation ? githubCopilotCliSettings);
                  ""
                }
                ${activate home.activation.claudeTrust}
                jaq -e '.defaultPermissionMode == "allow-all" and .theme == "dark"' .copilot/settings.json
                jaq -e '.model == "local" and (.trustedFolders | index("/local") != null and index("/etc/nixos") != null)' \
                  .copilot/config.json
                test "$(stat -c %a .claude.json)" = 600
                jaq -e '.numStartups == 3 and .projects["/local"].allowedTools == ["x"]
                  and .projects["/etc/nixos"].hasTrustDialogAccepted' .claude.json
                jaq -e '.permissions.ask == [] and .permissions.defaultMode == "bypassPermissions"' .claude/settings.json
                run() { "$@"; }
                ${home.activation.antigravityMcp.data}
                codex mcp list --json | jq -r 'map(select(.enabled).name) | sort[]' > codex
                jq -r '.mcpServers | keys[]' "$HOME/.gemini/config/mcp_config.json" > antigravity
                printf '%s\n' ${nixpkgs.lib.escapeShellArgs (builtins.attrNames claude)} > claude
                jaq --from toml -r '.mcp_servers | map(.name) | sort[]' .vibe/config.toml > vibe
                diff -u claude codex
                diff -u claude antigravity
                diff -u claude vibe

                instructions=${home.file.".codex/AGENTS.md".source}
                grep -qF 'agent-run --from` name is `codex`' "$instructions"
                cmp -n "$(wc -c < ${./home/AGENTS.md})" ${./home/AGENTS.md} "$instructions"

                touch "$out"
              '';
          antigravity-settings =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              miguel = self.nixosConfigurations.Miguels-Desktop.config.home-manager.users.miguel;
              managedModel = (builtins.fromJSON (builtins.readFile ./home/antigravity/settings.json)).model;
              activate =
                builtins.replaceStrings [ miguel.home.homeDirectory ] [ "." ]
                  miguel.home.activation.antigravitySettings.data;
            in
            pkgs.runCommand "antigravity-settings-test"
              {
                nativeBuildInputs = [ pkgs.jq ];
              }
              ''
                set -euo pipefail
                export HOME="$PWD"
                settings="$HOME/.gemini/antigravity-cli/settings.json"
                mkdir -p "$(dirname "$settings")"
                cat > "$settings" <<'EOF'
                {
                  "model": "old-model",
                  "toolPermission": "request-review",
                  "trustedWorkspaces": ["/tmp/local-ws"],
                  "permissions": {
                    "allow": ["command(local-only)"],
                    "ask": ["command(gh secret)"],
                    "deny": ["command(rm -rf)"]
                  }
                }
                EOF
                chmod 644 "$settings"
                ${activate}

                test "$(stat -c %a "$settings")" = "600"
                jq -e --arg m ${nixpkgs.lib.escapeShellArg managedModel} '
                  .model == $m and
                  .toolPermission == "always-proceed" and
                  (.trustedWorkspaces | index("/tmp/local-ws") != null and index("/etc/nixos") != null) and
                  .permissions.allow == ["command(local-only)"] and
                  (.permissions | has("ask") | not) and
                  .permissions.deny == ["command(rm -rf)"]
                ' "$settings" >/dev/null

                echo '{}' > "$settings"
                ${activate}
                jq -e '.toolPermission == "always-proceed" and (has("permissions") | not)' "$settings" >/dev/null
                touch "$out"
              '';
          windows-agents =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              miguel = self.nixosConfigurations.Miguels-Desktop.config.home-manager.users.miguel;
            in
            pkgs.runCommand "windows-agents-test" { nativeBuildInputs = [ pkgs.jaq ]; } ''
              set -euo pipefail
              sed 's|/mnt/c/Users/migue|.|g' ${miguel.lib.autonix.windowsSettings} > "$TMPDIR/settings"
              mkdir home && cd home
              mkdir .claude
              printf '[user]\n\tsigningkey = local\n' > .gitconfig
              echo '{"model": "local-model"}' > .claude/settings.json
              echo '{"numStartups": 3}' > .claude.json
              bash "$TMPDIR/settings"
              cp -r . "$TMPDIR/first"
              bash "$TMPDIR/settings"
              diff -r . "$TMPDIR/first"

              grep -q 'signingkey = local' .gitconfig
              test "$(sed -n 2p .gitconfig)" = $'\tpath = ~/.config/git/autonix'
              jaq -e '.model == "local-model" and .permissions.defaultMode == "bypassPermissions"' .claude/settings.json
              jaq -e '.numStartups == 3 and .projects["C:/Users/migue"].hasTrustDialogAccepted' .claude.json
              jaq --from toml -e '.approval_policy == "never" and (has("mcp_servers") | not)' .codex/config.toml
              jaq --from toml -e '.default_approval_policy == "auto-approve"' .vibe/config.toml
              jaq -e '.toolPermission == "always-proceed"' .gemini/antigravity-cli/settings.json
              for f in AGENTS.md .codex/AGENTS.md .vibe/AGENTS.md .gemini/config/AGENTS.md; do
                grep -q 'native Windows' "$f"
              done
              # Settings that point into NixOS would break on Windows.
              if grep -rnE '/nix/store|/etc/profiles|/run/current-system|/Users/miguel' \
                .claude/settings.json .claude.json .codex/config.toml .vibe/*.toml .gemini/antigravity-cli; then exit 1; fi

              jaq -e 'length == 7 and (del(.vibe) | all(
                (.url | test("windows|win32|64-bit")) and (.sha256 | test("^[0-9a-f]{64}$"))))' ${./windows/lock.json}
              grep -q "^mistral-vibe==$(jaq -r .vibe.version ${./windows/lock.json}) " ${./windows/vibe-requirements.txt}
              touch "$out"
            '';
          # Every host installs exactly the agent CLIs its profile's autonix.agents enables.
          agent-profiles =
            let
              inherit (nixpkgs) lib;
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              corporate = self.darwinConfigurations.MPCE-MBP-HKDC2N1VJ4.config.home-manager.users.AS33AI;
              personal = self.darwinConfigurations."Miguels-MacBook-Air".config.home-manager.users.miguel;
              clis = {
                claude-code = "claude";
                "claude-code@latest" = "claude";
                codex = "codex";
                antigravity-cli = "gemini";
                mistral-vibe = "mistral";
                copilot-cli = "copilot";
              };
              installed =
                c:
                map (n: clis.${n}) (
                  lib.filter (n: n != null && clis ? ${n}) (
                    map (x: x.name or x) (c.homebrew.casks or [ ] ++ c.homebrew.brews or [ ])
                    ++ map (p: p.pname or null) (
                      c.environment.systemPackages
                      ++ lib.concatMap (u: u.home.packages) (lib.attrValues c.home-manager.users)
                    )
                  )
                );
              extra = lib.concatLists (
                lib.mapAttrsToList (
                  host: h:
                  let
                    enabled = lib.concatMap (u: u.autonix.agents) (lib.attrValues h.config.home-manager.users);
                  in
                  map (a: "${host} installs ${a}, which its profile does not enable") (
                    lib.subtractLists enabled (installed h.config)
                  )
                  ++ map (a: "${host} enables ${a}, which it does not install") (
                    lib.subtractLists (installed h.config) enabled
                  )
                  ++ lib.optional (
                    lib.elem "copilot-cli" (map (x: x.name or x) (h.config.homebrew.casks or [ ]))
                    && lib.any (
                      u: lib.elem "copilot" u.autonix.agents && !(lib.elem "/opt/homebrew/bin" u.home.sessionPath)
                    ) (lib.attrValues h.config.home-manager.users)
                  ) "${host} installs copilot-cli without Homebrew's bin directory on the Copilot user's PATH"
                ) (self.darwinConfigurations // self.nixosConfigurations)
              );
            in
            assert lib.assertMsg (extra == [ ]) (lib.concatStringsSep "; " extra);
            assert lib.assertMsg (
              lib.hasInfix "plugin enable computer-use" corporate.home.activation.githubCopilotCliPlugins.data
              && lib.hasInfix "plugin enable browser-use" corporate.home.activation.githubCopilotCliPlugins.data
              && !(personal.home.activation ? githubCopilotCliPlugins)
            ) "Copilot built-in plugins must be enabled only for the corporate profile";
            pkgs.runCommand "agent-profiles" { } "touch $out";
          daily-update =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
            in
            pkgs.runCommand "daily-update-test"
              {
                nativeBuildInputs = [
                  pkgs.git
                  pkgs.jq
                  pkgs.python3
                ];
              }
              ''
                python3 ${./scripts}/create_pr_test.py
                touch "$out"
              '';
          disk-guard =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
            in
            pkgs.runCommand "disk-guard-test" { } ''
              bash ${./nixos/disk-guard-test.sh} ${./nixos/disk-guard.sh}
              touch "$out"
            '';
          agent-run =
            let
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              miguel = self.nixosConfigurations.Miguels-Desktop.config.home-manager.users.miguel;
            in
            pkgs.runCommand "agent-run-test" { } ''
              bash ${./home/agent-run/test.sh} ${miguel.lib.autonix.agentRun}/bin/agent-run
              touch "$out"
            '';
        };

      formatter.aarch64-darwin = nixpkgs.legacyPackages.aarch64-darwin.nixfmt;
    };
}
