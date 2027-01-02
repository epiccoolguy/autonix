{
  inputs,
  ...
}:
let
  certPath = "/usr/local/share/ca-certificates/cacerts.crt";
in
{
  imports = [ ./common.nix ];

  system.primaryUser = "AS33AI";

  # https://github.com/nix-community/home-manager/issues/6036
  users.users.AS33AI.home = "/Users/AS33AI";

  homebrew.casks = [
    "citrix-workspace"
    "copilot-cli"
    "soapui"
  ];

  homebrew.brews = [ "foundrylocal" ];

  nix-homebrew.taps."microsoft/homebrew-foundrylocal" = inputs.homebrew-foundrylocal;

  nix.extraOptions = ''
    ssl-cert-file = ${certPath}
  '';

  launchd.daemons.nix-daemon.serviceConfig.EnvironmentVariables.NIX_SSL_CERT_FILE = certPath;
}
