{
  config,
  pkgs,
  lib,
  ...
}:
let
  profileBin = "${config.home.profileDirectory}/bin";
  certDir = "/usr/local/share/ca-certificates";
  certPath = "${certDir}/cacerts.crt";
  trustStorePath = "${certDir}/java-truststore.jks";
  security = "/usr/bin/security";
  awk = "/usr/bin/awk";
  openssl = "${pkgs.openssl}/bin/openssl";
  keytool = "${pkgs.jdk}/bin/keytool";
  podman = "${pkgs.podman}/bin/podman";
  podmanMachine = "podman-machine-default";
  podmanCaPath = "/etc/pki/ca-trust/source/anchors/macos-cacerts.crt";
  podmanRegistryPath = "/etc/containers/registries.conf.d/100-nn-artifactory.conf";
  podmanRegistryConfig = pkgs.writeText "nn-artifactory-registries.conf" ''
    [[registry]]
    prefix = "docker.io"
    location = "nn-docker.artifactory.insim.biz"
  '';
in
{
  imports = [ ./common.nix ];

  home.packages = with pkgs; [
    jfrog-cli
    sonarqube-cli
    sonar-scanner-cli
  ];

  # Work has GitHub Copilot only.
  autonix.agents = [ "copilot" ];
  # Copilot at work serves mostly OpenAI models: the light one by default, the strongest for --deep.
  autonix.agentModels.copilot = {
    default = "gpt-6-luna";
    deep = "gpt-6.2-sol";
  };

  home.username = "AS33AI";
  home.homeDirectory = "/Users/AS33AI";
  home.sessionPath = [ "/opt/homebrew/bin" ];

  programs.git.settings.user.email = "miguel.lo-a-foe@nn.nl";

  programs.git.settings = {
    credential."https://gitlab.insim.biz".useHttpPath = false;
    credential."https://dev.azure.com" = {
      msauthUseDefaultAccount = true;
      msauthFlow = "system";
    };
  };

  # Corporate Artifactory PyPI mirror -- corporate-only (moved out of
  # common.nix, which broke uvx package resolution for personal-profile tools
  # off the corporate VPN). Only the AS33AI profile needs it.
  programs.uv.settings.index = [
    {
      name = "nn-pypi";
      publish-url = "https://artifactory.insim.biz/artifactory/api/pypi/nn-pypi";
      url = "https://artifactory.insim.biz/artifactory/api/pypi/nn-pypi/simple";
      default = true;
    }
  ];

  programs.vscode.profiles.default.extensions = with pkgs.vscode-marketplace; [
    github.copilot-chat
    sonarsource.sonarlint-vscode
  ];

  # Cmd+Shift+I opens a Copilot CLI session in the editor.
  programs.vscode.profiles.default.keybindings = [
  ];

  programs.vscode.profiles.default.userSettings = {
    "chat.defaultConfiguration" = {
      mode = "interactive";
      approvals = "allowAll";
    };
    "sonarlint.connectedMode.connections.sonarqube" = [
      {
        connectionId = "sonarqube.insim.biz";
        serverUrl = "https://sonarqube.insim.biz";
      }
    ];
  };

  # The Copilot harness reads its native MCP config from ~/.copilot/mcp-config.json.
  # Read-only; `sonar run mcp` uses the CLI's Keychain login, so no token lives in a file.
  home.file.".copilot/mcp-config.json" = {
    text = builtins.toJSON {
      mcpServers.sonarqube = {
        type = "stdio";
        command = "${profileBin}/sonar";
        args = [
          "run"
          "mcp"
          "--read-only"
          "--transport"
          "stdio"
        ];
        env = {
          PATH = "${profileBin}:/usr/bin:/bin:/usr/sbin:/sbin";
          NODE_EXTRA_CA_CERTS = certPath;
        };
      };
    };
    force = true;
  };

  # Plugin enablement is CLI-managed state, so use Copilot's supported command.
  home.activation.githubCopilotCliPlugins = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    copilot=/opt/homebrew/bin/copilot
    "$copilot" plugin enable computer-use
    "$copilot" plugin enable browser-use
  '';

  # Copilot sessions read user instructions from ~/.copilot/instructions, not the VS Code
  # profile. `sonar integrate copilot` writes its own sonarqube.instructions.md there.
  home.file.".copilot/instructions/sonarqube-code.instructions.md".source =
    ./copilot/sonarqube-code.instructions.md;

  # Session variables rather than zsh initContent, so non-interactive shells
  # (agents' `zsh -c`, bash) trust the corporate CAs too.
  home.sessionVariables = {
    NIX_SSL_CERT_FILE = certPath;
    NODE_EXTRA_CA_CERTS = certPath;
    REQUESTS_CA_BUNDLE = certPath;
    CURL_CA_BUNDLE = certPath;
    AWS_CA_BUNDLE = certPath;
    ORT_DISABLE_TELEMETRY = "1";
    JAVA_TOOL_OPTIONS = "-Djavax.net.ssl.trustStore=${trustStorePath} -Djavax.net.ssl.trustStorePassword=changeit";
  };

  # impure
  home.activation.exportKeychainCerts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -euo pipefail
    echo "Exporting macOS keychain certificates..." >&2
    mkdir -p ${lib.escapeShellArg certDir}
    ${security} export -t certs -p -k /System/Library/Keychains/SystemRootCertificates.keychain > ${lib.escapeShellArg certPath}
    ${security} export -t certs -p -k /Library/Keychains/System.keychain >> ${lib.escapeShellArg certPath}
    chmod 0644 ${lib.escapeShellArg certPath}
  '';

  # `podman machine ssh` runs ssh, which Home Manager's activation PATH lacks.
  home.extraActivationPath = [ pkgs.openssh ];

  home.activation.syncPodmanTrust = lib.hm.dag.entryAfter [ "exportKeychainCerts" ] ''
    set -euo pipefail
    podman='${podman}'
    machine='${podmanMachine}'
    subidRange='100000-165535'
    subidEntry='core:100000:65536'
    migrationMarker='/var/lib/autonix/podman-rootless-idmap-v1'
    machineState=$("$podman" machine inspect --format '{{.State}}' "$machine" 2>/dev/null || true)
    if [ -z "$machineState" ]; then
      echo "Podman machine '$machine' not found; CA bundle and registry mirror were not synced." >&2
    else
      startedMachine=0
      if [ "$machineState" != running ]; then
        "$podman" machine start "$machine"
        startedMachine=1
      fi
      stopStartedMachine() {
        if [ "$startedMachine" -eq 1 ]; then
          "$podman" machine stop "$machine"
        fi
      }
      trap stopStartedMachine EXIT

      # Rootless Podman applies subordinate ID changes after its state is migrated.
      mappingChanged=0
      if ! "$podman" machine ssh "$machine" sudo grep -qxF "$subidEntry" /etc/subuid; then
        "$podman" machine ssh "$machine" sudo usermod --add-subuids "$subidRange" core
        mappingChanged=1
      fi
      if ! "$podman" machine ssh "$machine" sudo grep -qxF "$subidEntry" /etc/subgid; then
        "$podman" machine ssh "$machine" sudo usermod --add-subgids "$subidRange" core
        mappingChanged=1
      fi
      if [ "$mappingChanged" -eq 1 ] || ! "$podman" machine ssh "$machine" sudo test -f "$migrationMarker"; then
        echo "Migrating rootless Podman to use the configured subordinate ID ranges..." >&2
        "$podman" machine ssh "$machine" podman system migrate
        "$podman" machine ssh "$machine" sudo mkdir -p /var/lib/autonix
        "$podman" machine ssh "$machine" sudo touch "$migrationMarker"
      fi

      syncFile() {
        sourceFile=$1
        targetFile=$2
        sourceHash=$(${pkgs.coreutils}/bin/sha256sum "$sourceFile" | cut -d ' ' -f 1)
        if "$podman" machine ssh "$machine" sudo test -f "$targetFile"; then
          targetHash=$("$podman" machine ssh "$machine" sudo sha256sum "$targetFile" | cut -d ' ' -f 1)
        else
          targetHash=""
        fi
        if [ "$sourceHash" != "$targetHash" ]; then
          "$podman" machine ssh "$machine" sudo mkdir -p "$(${pkgs.coreutils}/bin/dirname "$targetFile")"
          "$podman" machine ssh "$machine" sudo tee "$targetFile" < "$sourceFile" >/dev/null
          "$podman" machine ssh "$machine" sudo chmod 0644 "$targetFile"
          fileChanged=1
        else
          fileChanged=0
        fi
      }

      syncFile ${lib.escapeShellArg certPath} ${lib.escapeShellArg podmanCaPath}
      if [ "$fileChanged" -eq 1 ]; then
        "$podman" machine ssh "$machine" sudo update-ca-trust
      fi
      syncFile ${lib.escapeShellArg podmanRegistryConfig} ${lib.escapeShellArg podmanRegistryPath}
    fi
  '';

  # impure as well
  home.activation.buildJavaTrustStore = lib.hm.dag.entryAfter [ "exportKeychainCerts" ] ''
    set -euo pipefail
    echo "Importing macOS keychain certificates into Java trust store..." >&2
    jdkCacertsSrc=${pkgs.jdk}/lib/security/cacerts
    jdkMarkerPath=${lib.escapeShellArg trustStorePath}.jdk-src
    # Reseed from the JDK's bundled cacerts whenever pkgs.jdk changes (new store path), not just on first run.
    if [ ! -f ${lib.escapeShellArg trustStorePath} ] || [ "$(cat "$jdkMarkerPath" 2>/dev/null)" != "$jdkCacertsSrc" ]; then
      cp "$jdkCacertsSrc" ${lib.escapeShellArg trustStorePath}
      chmod 0644 ${lib.escapeShellArg trustStorePath}
      echo "$jdkCacertsSrc" > "$jdkMarkerPath"
    fi
    imported=0
    workdir=$(mktemp -d)
    trap 'rm -rf "$workdir"' EXIT

    cp ${lib.escapeShellArg certPath} "$workdir/bundle.pem"

    ${awk} 'BEGIN{n=0;out=""}
      /-----BEGIN CERTIFICATE-----/ {out=$0;next}
      /-----END CERTIFICATE-----/ {out=out"\n"$0; n++; file=sprintf("%s/cert_%04d.pem", d, n); print out > file; close(file); out=""; next}
      { if(out!="") out=out"\n"$0 }
    ' d="$workdir" ${lib.escapeShellArg certPath}

    for c in "$workdir"/cert_*.pem; do
      [ -s "$c" ] || continue
      fp=$(${openssl} x509 -in "$c" -noout -fingerprint -sha256 | sed 's/.*=//;s/://g')
      alias=hm-$fp
      # Suppress normal output of list (stdout), keep stderr for errors
      if ! ${keytool} -list -keystore ${lib.escapeShellArg trustStorePath} -storepass changeit -alias "$alias" >/dev/null; then
        if ${keytool} -importcert -noprompt -trustcacerts -alias "$alias" -file "$c" -keystore ${lib.escapeShellArg trustStorePath} -storepass changeit >/dev/null 2>&1; then
          imported=$((imported+1))
        fi
      fi
    done
    echo "...$imported certificates imported into ${trustStorePath}." >&2
  '';
}
