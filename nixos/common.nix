{
  pkgs,
  inputs,
  ...
}:
{
  wsl.enable = true;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    keep-outputs = true;
    keep-derivations = true;
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
  nix.optimise.automatic = true;
  nix.gc = {
    automatic = true;
    dates = "Sun 03:15";
    options = "--delete-older-than 14d";
  };
  # The WSL disk only grows; fstrim hands freed blocks back to the sparse VHD.
  services.fstrim.enable = true;

  system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;
  # The NixOS-WSL release install.ps1 installs from.
  system.stateVersion = "26.11";

  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;

  # Vendor-built binaries (VS Code and Zed remote servers) expect the standard Linux loader.
  programs.nix-ld.enable = true;
  programs.zsh.enable = true;

  # Claude Code's and Codex's sandboxes run on bubblewrap; Claude's also needs socat.
  environment.systemPackages = [
    pkgs.bubblewrap
    pkgs.socat
    inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.copilot-cli
  ];

  # Rootful docker: kind supports it best. podman stays available from home.packages and
  # needs the system containers config (policy.json, registries).
  virtualisation.docker.enable = true;
  virtualisation.containers.enable = true;

  # kind and k3s exhaust the defaults with a few clusters' worth of watchers.
  boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 524288;
    "fs.inotify.max_user_instances" = 512;
  };

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
}
