{
  pkgs,
  inputs,
  ...
}:
{
  imports = [ ./common.nix ];

  wsl.defaultUser = "miguel";

  users.users.miguel = {
    # The repo's agent configs (home/claude, home/codex, home/vibe) hard-code the macOS home.
    home = "/Users/miguel";
    shell = pkgs.zsh;
    extraGroups = [ "docker" ];
    openssh.authorizedKeys.keys = [
      "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20AAAAIbmlzdHAyNTYAAABBBPO6bsiDodXwvS5joLFdMYcvL0vO2TW8p/zkmUjrV5hVlU3XhvWJfSlSwLWJLdwxsGDeG+fbEniY60xDpqoJKMoAAAAEc3NoOg== miguel@Miguels-MacBook-Air"
    ];
  };

  # The casks in darwin/miguel.nix.
  environment.systemPackages = with inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}; [
    antigravity-cli
    claude-code
    codex
    mistral-vibe
    # 1Password's WSL integration is the Windows op.exe; scripts such as mlzw-admin call `op`.
    # Not in the bootstrap: it is a per-user package, which the elevated winget may not install (0x8A15007D).
    (pkgs.writeShellScriptBin "op" ''
      command -v op.exe >/dev/null || {
        echo "op: op.exe missing; run the bootstrap from a non-admin PowerShell, or: winget install -e --id AgileBits.1Password.CLI" >&2
        exit 127
      }
      exec op.exe "$@"
    '')
  ];
}
