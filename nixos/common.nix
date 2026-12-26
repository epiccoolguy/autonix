{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
{
  wsl.enable = true;

  # nixpkgs a06ec51cfa (NixOS/nixpkgs#603826): NixOS-WSL's /bin holds more than sh, so the
  # /bin -> usr/bin migration leaves /.bin.tmp behind and every later activation fails.
  # Drop this once the locked nixpkgs contains that commit.
  system.activationScripts.binsh = lib.mkForce (
    lib.stringAfter [ "stdio" ] (
      lib.optionalString config.environment.createBinSh ''
        mkdir -p -m 0755 /usr/bin
        ln -sfn "${config.environment.binsh}" /usr/bin/.sh.tmp
        mv /usr/bin/.sh.tmp /usr/bin/sh

        rm -rf /.bin.tmp
        ln -sfn usr/bin /.bin.tmp
        if [ -d /bin ] && [ ! -L /bin ]; then
          mv --exchange --no-target-directory /.bin.tmp /bin
          rm -rf /.bin.tmp
        else
          mv --no-target-directory /.bin.tmp /bin
        fi
      ''
    )
  );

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
    # Same CLIs as darwin/common.nix's brews and casks.
    # Nix's az cannot add extensions at runtime (no pip), so azure-devops is built in.
    (pkgs.azure-cli.withExtensions [ pkgs.azure-cli.extensions.azure-devops ])
    pkgs.powershell
    pkgs.bubblewrap
    pkgs.socat
    # xdg-open for WSL (wslu is archived): links, e.g. from gh auth login, open in the Windows browser.
    # explorer.exe exits 1 even when it opened the link.
    (pkgs.writeShellScriptBin "xdg-open" ''/mnt/c/Windows/explorer.exe "$1" || true'')
  ];

  # Rootful docker: kind supports it best. podman stays available from home.packages and
  # needs the system containers config (policy.json, registries).
  virtualisation.docker.enable = true;
  virtualisation.containers.enable = true;

  # Containers removed without -v leave their anonymous volumes behind; on WSL they fill the
  # Windows drive. docker.autoPrune would also remove stopped containers.
  systemd.services.docker-volume-prune = {
    description = "Remove unused anonymous Docker volumes";
    after = [ "docker.service" ];
    # Not requires: that would start Docker after disk-guard stopped it.
    requisite = [ "docker.service" ];
    startAt = "daily";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe config.virtualisation.docker.package} volume prune --force";
    };
  };
  systemd.timers.docker-volume-prune.timerConfig.Persistent = true;

  systemd.services.disk-guard = {
    description = "Keep the Windows drive from filling up";
    unitConfig.ConditionPathIsMountPoint = "/mnt/c";
    startAt = "minutely";
    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "disk-guard";
      RuntimeDirectoryPreserve = true;
      TimeoutStartSec = "5min";
      ExecStart = lib.getExe (
        pkgs.writeShellApplication {
          name = "disk-guard";
          runtimeInputs = [
            config.virtualisation.docker.package
            config.systemd.package
            pkgs.coreutils
          ];
          text = builtins.readFile ./disk-guard.sh;
        }
      );
    };
  };
  systemd.timers.disk-guard.timerConfig.AccuracySec = "5s";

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
