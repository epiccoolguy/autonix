{
  pkgs,
  inputs,
  ...
}:
{
  imports = [ ./common.nix ];

  wsl.defaultUser = "miguel";
  time.timeZone = "Europe/Amsterdam";

  users.users.miguel = {
    # The repo's agent configs (home/claude, home/codex, home/vibe) hard-code the macOS home.
    home = "/Users/miguel";
    shell = pkgs.zsh;
    extraGroups = [ "docker" ];
    # Starts the user manager at boot, so user timers (agent token renewal) run with nobody signed in.
    linger = true;
    openssh.authorizedKeys.keys = [
      "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20AAAAIbmlzdHAyNTYAAABBBPO6bsiDodXwvS5joLFdMYcvL0vO2TW8p/zkmUjrV5hVlU3XhvWJfSlSwLWJLdwxsGDeG+fbEniY60xDpqoJKMoAAAAEc3NoOg== miguel@Miguels-MacBook-Air"
    ];
  };

  # mlzw-hp's control plane, which mlzw-infra's build-agent-kubeconfig.sh reaches over ssh. Matches
  # the Mac's known_hosts; update it here if the node is reinstalled.
  programs.ssh.knownHosts."172.22.20.10".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP9w90i52qsqXD0oh6qY2Hjs1vJSyD6uN37mrapJ2iQy";

  # The casks in darwin/miguel.nix.
  environment.systemPackages = with inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}; [
    antigravity-cli
    claude-code
    codex
    mistral-vibe
    # 1Password's WSL integration is the Windows op.exe; scripts such as mlzw-admin call `op`.
    # Not in the bootstrap: it is a per-user package, which the elevated winget may not install (0x8A15007D).
    # Services and ssh logins lack the Windows PATH, so fall back to winget's install location.
    (pkgs.writeShellScriptBin "op" ''
      exe=$(command -v op.exe || ls /mnt/c/Users/*/AppData/Local/Microsoft/WinGet/Packages/AgileBits.1Password.CLI_*/op.exe 2>/dev/null | head -n1)
      [ -n "$exe" ] || {
        echo "op: install the 1Password CLI from a non-admin PowerShell: winget install -e --id AgileBits.1Password.CLI" >&2
        exit 127
      }
      exec "$exe" "$@"
    '')
  ];
}
