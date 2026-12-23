{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentNames = [
    "claude"
    "codex"
    "gemini"
    "mistral"
    "copilot"
  ];
  agentRun = pkgs.writeShellApplication {
    name = "agent-run";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.gnugrep
      pkgs.findutils
      pkgs.gnused
      pkgs.jq
    ];
    text = ''
      host_agents="${lib.concatStringsSep " " config.autonix.agents}"
      host_models=${lib.escapeShellArg (builtins.toJSON config.autonix.agentModels)}
    ''
    + builtins.readFile ./agent-run.sh;
  };
in
{
  options.autonix.agents = lib.mkOption {
    type = lib.types.listOf (lib.types.enum agentNames);
    default = [ "copilot" ];
    description = "Agents this host delegates to and reviews with through agent-run; see home/agents/delegation.md.";
  };

  options.autonix.agentModels = lib.genAttrs agentNames (agent: {
    default = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Model for ordinary ${agent} jobs; null keeps ${agent}'s own default.";
    };
    deep = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Model for `--deep` ${agent} jobs (architecture, design, complex reviews); null falls back to `default`.";
    };
  });

  config = {
    lib.autonix.agentRun = agentRun;
    home.packages = [ agentRun ];
  };
}
