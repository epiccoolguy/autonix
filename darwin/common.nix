{
  pkgs,
  config,
  inputs,
  ...
}:
{
  nix.settings.experimental-features = "nix-command flakes";
  nix.settings.keep-outputs = true;
  nix.settings.keep-derivations = true;
  nix.optimise.automatic = true;
  # optimise only deduplicates; without GC every generation stays forever (157 GB of /nix by 2026-12-02).
  nix.gc = {
    automatic = true;
    interval = {
      Weekday = 0;
      Hour = 3;
      Minute = 15;
    };
    options = "--delete-older-than 14d";
  };

  # Keep the reported version aligned with the overridden brew-src input.
  nix-homebrew.package = inputs.nix-homebrew.inputs.brew-src // {
    name = "brew-7.0.11";
    version = "7.0.11";
  };

  system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;
  system.stateVersion = 6;

  nixpkgs.hostPlatform = "aarch64-darwin";

  homebrew = {
    enable = true;
    taps = map (name: {
      inherit name;
      trusted = true;
    }) (builtins.attrNames config.nix-homebrew.taps);
    onActivation.cleanup = "zap";
    onActivation.autoUpdate = true;
    onActivation.upgrade = true;
    brews = [
      "powershell"
    ];
    casks = [
      # Not nixpkgs: its azure-cli needs fabric 3.2.3, which requires invoke<3 while
      # nixpkgs ships invoke 3, so it does not build and blocked every daily flake
      # update from 2026-10-25. Homebrew moved azure-cli from a formula to a cask; it
      # bundles its own Python. Add the DevOps extension once:
      # az extension add --name azure-devops
      "azure-cli"
      "drawio"
      "git-credential-manager"
      "visual-studio-code"
      "windows-app"
    ];
  };

  fonts.packages = with pkgs; [
    nerd-fonts.monaspace
  ];

  system.defaults = {
    NSGlobalDomain = {
      "com.apple.trackpad.scaling" = 3.0; # Set "Tracking speed" to "Fast"
      "com.apple.trackpad.forceClick" = true; # Enable "Force Click and haptic feedback"
      KeyRepeat = 2; # Set "Key repeat rate" to "Fast"
      InitialKeyRepeat = 15; # Set "Delay until repeat" to "Short"
      "com.apple.keyboard.fnState" = true; # "Use F1, F2, etc as standard function keys"
      NSDocumentSaveNewDocumentsToCloud = false; # Disable saving to iCloud by default
    };

    trackpad = {
      FirstClickThreshold = 2; # Set "Click" to "Firm"
    };

    dock = {
      tilesize = 16;
      magnification = true;
      largesize = 128;
      autohide = true;
      autohide-delay = 0.0;
      autohide-time-modifier = 1.0;
      show-recents = false;
      mru-spaces = false;
      expose-group-apps = true;
      wvous-tl-corner = 1; # Disable hot corners
      wvous-tr-corner = 1;
      wvous-bl-corner = 1;
      wvous-br-corner = 1;
    };

    finder = {
      AppleShowAllExtensions = true;
      AppleShowAllFiles = true;
      ShowPathbar = true;
      ShowStatusBar = true;
      FXPreferredViewStyle = "Nlsv";
      _FXSortFoldersFirst = true;
      _FXSortFoldersFirstOnDesktop = true;
      FXDefaultSearchScope = "SCcf";
      FXEnableExtensionChangeWarning = false;
      NewWindowTarget = "Home";
    };

    spaces = {
      spans-displays = false;
    };

    screencapture = {
      disable-shadow = true; # Disable shadow in screenshots
    };
  };

  programs.zsh.enable = true;

  security.pam.services.sudo_local.touchIdAuth = true;

  nixpkgs.config.allowUnfree = true;
}
