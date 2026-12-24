# 0008. Use Copilot's native SonarQube MCP configuration

Status: accepted. Supersedes the MCP configuration and ownership decisions in [0001](0001-sonar-agent-early-pr-checks.md).

## Context

The corporate profile no longer uses VS Code's Local agent harness. Its profile `mcp.json` uses the legacy editor-managed `servers` format, while the Copilot SDK harness reads the native `~/.copilot/mcp-config.json` format. The file written by `sonar integrate copilot` already uses that native format, but its `sonar` command relies on the launching process's `PATH` and it does not enable the read-only MCP mode.

The CLI integration also installs secret-scanning hooks and the SonarQube plugin. Each is a separate component: the interactive **Customize** choice can decline the MCP server, but `--non-interactive` and **Install recommended** always include it.

## Decision

Home Manager owns `~/.copilot/mcp-config.json` and configures the SonarQube MCP with the absolute Nix profile path and `--read-only`. The MCP entry also sets `PATH` to include the Nix profile so `sonar` can find Podman when Copilot starts outside a login shell. It sets `NODE_EXTRA_CA_CERTS` for the same reason: `sonar` mounts that bundle into the container, which otherwise trusts only public CAs. `--transport stdio` selects the local container directly because `sonarqube.insim.biz` does not provide hosted MCP. Remove the unused VS Code profile `mcp.json`.

Continue using `sonar integrate copilot` to install its hooks and plugin: choose **Customize** and decline (or remove, if already installed) the MCP server. Removing it deletes the config file when no other server is listed, so run `switch` afterwards.

```mermaid
sequenceDiagram
    actor User
    participant Nix as Home Manager
    participant Copilot as Copilot SDK harness
    participant CLI as Sonar CLI MCP
    participant Sonar as SonarQube Server
    User->>CLI: sonar integrate copilot
    Note over User,CLI: Customize: decline the MCP server
    CLI->>User: Install secret-scanning hooks and SonarQube plugin
    User->>Nix: Activate Home Manager
    Nix->>Copilot: Install native read-only MCP config
    Copilot->>CLI: sonar run mcp --read-only --transport stdio
    CLI->>Sonar: Query using CLI Keychain login
```

## Alternatives

- Keep the VS Code profile `mcp.json`: it is for the deprecated Local harness and is not the native Copilot SDK configuration.
- Keep the CLI-generated MCP entry: it uses the native format, but depends on `PATH` lookup and does not set read-only mode. The installer has no option to address either difference.

## Consequences

Home Manager is the source of truth for the Copilot MCP registration; no token is stored in Nix or a config file. The file is a read-only store link, so servers cannot be added with `copilot mcp add`; add them in Nix.

The Sonar CLI remains responsible for its hooks and plugin. Installing its MCP component while the managed file is active fails on the read-only file and aborts the run before the plugin is installed; rerun with **Customize** and decline or remove it. If that component is still recorded as installed, the CLI retries it after each upgrade; the attempt fails silently and leaves the managed file intact (tested with 1.14.0).
