{
  config,
  lib,
  pkgs,
  ...
}:
let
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
    ''
    + builtins.readFile ./agent-run.sh;
  };
in
{
  options.autonix.agents = lib.mkOption {
    type = lib.types.listOf (
      lib.types.enum [
        "claude"
        "codex"
        "gemini"
        "mistral"
        "copilot"
      ]
    );
    default = [ "copilot" ];
    description = "Agents this host delegates to and reviews with through agent-run; see home/agents/delegation.md.";
  };

  config = {
    lib.autonix.agentRun = agentRun;
    home.packages = [ agentRun ];
  };
}
