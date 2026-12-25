# The agents on the Windows side of Miguels-Desktop, for work that needs Windows itself (ADR 0009).
# Their settings and instructions derive from the ones in this profile and are copied, because
# Windows can't follow links into the Nix store. `switch-windows` applies them and installs the CLIs,
# outside the Home Manager activation, so trouble on Windows can't fail the NixOS rebuild.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  windowsHome = "/mnt/c/Users/migue";
  json = pkgs.formats.json { };
  toml = pkgs.formats.toml { };
  file = name: config.home.file.${name}.source;

  instructions = pkgs.runCommand "windows-agent-instructions" { } (
    ''
      mkdir -p $out/.claude/agents $out/.config/git $out/.codex $out/.vibe $out/.gemini/config
      for home in .claude .agents .gemini/config; do
        mkdir -p $out/$home/skills
        ${lib.concatMapAttrsStringSep "\n" (
          name: source: "cp -rL ${source} $out/$home/skills/${name}"
        ) config.lib.autonix.skills}
      done
      cp -rL ${file ".config/agents"} $out/.config/agents
      cp ${file ".claude/CLAUDE.md"} $out/.claude/CLAUDE.md
      cp ${file ".claude/agents/code-reviewer.md"} $out/.claude/agents/code-reviewer.md
      cp ${./claude/statusline.sh} $out/.claude/statusline.sh
      cp ${gitConfig} $out/.config/git/autonix
    ''
    +
      lib.concatMapStrings
        (name: ''
          cat ${file name} ${./windows/AGENTS.md} > $out/${name}
        '')
        [
          "AGENTS.md"
          ".codex/AGENTS.md"
          ".vibe/AGENTS.md"
          ".gemini/config/AGENTS.md"
        ]
  );

  gitConfig = pkgs.writeText "windows-gitconfig" (
    lib.generators.toGitINI {
      user = { inherit (config.programs.git.settings.user) name email; };
      core = {
        autocrlf = false;
        longpaths = true;
      };
      credential."https://github.com".helper = [
        ""
        "!gh auth git-credential"
      ];
    }
  );

  claudeSettings =
    removeAttrs (lib.importJSON ./claude/settings.json) [
      # They call agent-run and the Codex plugin's broker, which are not on Windows.
      "hooks"
      "enabledPlugins"
      "extraKnownMarketplaces"
      "preferredNotifChannel"
    ]
    // {
      env = {
        CLAUDE_CODE_GIT_BASH_PATH = ''C:\Users\migue\.local\share\autonix\git\current\bin\bash.exe'';
        DISABLE_AUTOUPDATER = "1";
      };
    };

  # MCP servers are left out: they need this profile's Nix paths and mlzw credentials.
  codexSettings = removeAttrs config.programs.codex.settings [ "mcp_servers" ] // {
    check_for_update_on_startup = false;
    projects.${''C:\Users\migue''}.trust_level = "trusted";
  };

  merge =
    {
      path,
      settings,
      format ? json,
      jqOperation ? "$dynamic * $static",
    }:
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs jqOperation;
      format = if format == json then "json" else "toml";
      empty = "{}";
      path = "${windowsHome}/${path}";
      staticSettings = format.generate "windows-${baseNameOf path}" settings;
      mode = "600";
    };

  settings = pkgs.writeShellScript "windows-agent-settings" ''
    set -euo pipefail
    errorEcho() { echo "switch-windows: $*" >&2; }
    ${pkgs.coreutils}/bin/cp -r --no-preserve=all ${instructions}/. ${windowsHome}/
    # Included first, so the user's own global Git settings win.
    gitconfig=
    if [[ -e ${windowsHome}/.gitconfig ]]; then gitconfig=$(cat ${windowsHome}/.gitconfig); fi
    if [[ "$gitconfig" != *'~/.config/git/autonix'* ]]; then
      printf '[include]\n\tpath = ~/.config/git/autonix\n%s\n' "$gitconfig" > ${windowsHome}/.gitconfig.new
      mv -f ${windowsHome}/.gitconfig.new ${windowsHome}/.gitconfig
    fi
    ${merge {
      path = ".claude/settings.json";
      settings = claudeSettings;
    }}
    ${merge {
      path = ".claude.json";
      settings.projects."C:/Users/migue".hasTrustDialogAccepted = true;
    }}
    ${merge {
      path = ".codex/config.toml";
      format = toml;
      settings = codexSettings;
    }}
    ${merge {
      path = ".vibe/config.toml";
      format = toml;
      settings = lib.importTOML ./vibe/config.toml // {
        enable_update_checks = false;
      };
      jqOperation = ''
        ($dynamic * $static)
        | .applied_migrations = (($dynamic.applied_migrations // []) + $static.applied_migrations | unique)
      '';
    }}
    ${merge {
      path = ".vibe/trusted_folders.toml";
      format = toml;
      settings.trusted = [ ''C:\Users\migue'' ];
      jqOperation = ''
        {untrusted: []} + $dynamic | .trusted = ((.trusted // []) + $static.trusted | unique)
      '';
    }}
    ${merge {
      path = ".gemini/antigravity-cli/settings.json";
      settings = lib.importJSON ./antigravity/settings.json // {
        trustedWorkspaces = [ ''C:\Users\migue'' ];
      };
      jqOperation = ''
        ($dynamic * $static)
        | .trustedWorkspaces = (($dynamic.trustedWorkspaces // []) + $static.trustedWorkspaces | unique)
        | if .permissions then del(.permissions.ask) else . end
      '';
    }}
  '';
in
{
  lib.autonix.windowsSettings = settings;

  home.packages = [
    (pkgs.writeShellApplication {
      name = "switch-windows";
      runtimeInputs = with pkgs; [
        curl
        jq
        libiconv
        util-linux
      ];
      runtimeEnv = {
        WINDOWS_HOME = windowsHome;
        SETTINGS = settings;
        LOCK = ../windows/lock.json;
        REQUIREMENTS = ../windows/vibe-requirements.txt;
        ENVIRONMENT_PS1 = ../windows/environment.ps1;
      };
      text = builtins.readFile ../windows/switch-windows.sh;
    })
  ];
}
