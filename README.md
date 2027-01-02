# autonix

Automatically set up a system using Nix.

1. Sign into the App Store
2. Install [Xcode](https://apps.apple.com/en/app/xcode/id497799835) from the App Store
3. Run:

   ```sh
   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/epiccoolguy/autonix/HEAD/install.sh)"
   ```

   In case you are behind a corporate VPN that intercepts all TLS traffic with a man-in-the-middle attack:

   ```sh
   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/epiccoolguy/autonix/HEAD/install.sh)" --ca-bundle
   ```

   The corporate profile uses the exported macOS CA bundle for both Nix downloads and the daemon's source fetches. If IT rotates the CA, refresh the bundle with `createcacerts` before rebuilding.

   The bootstrap also creates `/etc/nix-darwin.worktrees`, owned by the current user, so agents can create isolated worktrees beside the checkout.

The `AS33AI` profile includes JFrog CLI (`jf`). Authenticate to Artifactory separately before using it with private repositories; the flake does not configure credentials.

On macOS, `switch` explicitly trusts the Homebrew taps declared in `nix-homebrew.taps` for the selected host. Those taps do not need a separate `brew trust` command.

## Windows (NixOS-WSL)

`Miguels-Desktop` is a Windows PC running [NixOS-WSL](https://github.com/nix-community/NixOS-WSL), for heavy mlzw work and long-running agent sessions; [ADR 0002](docs/adr/0002-windows-nixos-wsl.md) records why. In an administrator PowerShell, run:

```powershell
irm https://raw.githubusercontent.com/epiccoolguy/autonix/HEAD/install.ps1 | iex
```

The script is idempotent: it renames the PC, installs WSL (reboot, then run it again), installs the Windows apps in `windows/configuration.winget`, writes `~/.wslconfig`, imports NixOS, builds this flake's `Miguels-Desktop` host, opens ssh (only) through the Hyper-V firewall to private networks (LAN and VPN) and registers a task that keeps WSL running from boot. The bootstrap needs no Git on Windows: the repo is cloned inside NixOS at `/etc/nixos`, where `nixos-rebuild` looks by default. A checkout at the earlier `/etc/nix-darwin` is moved there, with the image's own `/etc/nixos` kept as `/etc/nixos.before-autonix`. `switch` updates NixOS and the Windows agents (below); rerun the script after it changes, to apply its own Windows side (such as the firewall rule).

WSL gets half the RAM and logical processors, and it hands its idle page cache back to Windows within minutes. To free everything for Windows, run `wsl --shutdown` (it stops every WSL distribution, ending every session and server in NixOS); `Start-ScheduledTask autonix-wsl` starts it again, as does the next boot.

Then sign in once on the desktop with separate per-machine logins (`gh auth login`, `claude`, `codex`, `agy`, `vibe`), install the 1Password CLI for `op` and `mlzw-admin` in WSL from a non-admin PowerShell (`winget install -e --id AgileBits.1Password.CLI`; it is a per-user package, which the elevated bootstrap may not install), and reach it from the Mac with `ssh miguel@Miguels-Desktop.local` or Remote Control. Browser checks run in the desktop's own Chrome through Claude in Chrome (select the Windows browser; `/chrome` refuses WSL, so as a workaround the shell adds `--chrome` when `claude` runs with no arguments or options first; `claude "prompt"` starts without it), against dev servers on `localhost`; only ssh reaches the desktop from the network.

The same four agents run natively on Windows, for work that needs Windows itself, such as Microsoft Access ([ADR 0009](docs/adr/0009-windows-agents.md)). After NixOS, `switch` (without arguments) runs `switch-windows`, which copies their settings and instructions to `C:\Users\migue` and installs the versions in `windows/lock.json`, without administrator rights. Open a new PowerShell and sign in to each once: `gh auth login`, `claude`, `codex`, `agy`, `vibe`. After a manual `nix flake update`, run `windows/update-lock.sh` to move the Windows versions along.

For the mlzw MCP servers, turn on 1Password's Settings > Developer > "Use the SSH agent" (ssh to the cluster nodes goes through it), then mint this machine's own agent credentials from a clone of mlzw-infra (`git clone https://github.com/mlzw-dev/mlzw-infra`, which the shell's `git` wrapper puts in `~/github.com/mlzw-dev/mlzw-infra`): `scripts/build-agent-kubeconfig.sh`, then `mlzw-admin bash -c 'ARGOCD_BOOTSTRAP_KUBECONFIG="$KUBECONFIG" scripts/build-argocd-agent-token.sh'` and `mlzw-admin bash -c 'ARGOCD_BOOTSTRAP_KUBECONFIG="$KUBECONFIG" scripts/build-argocd-agent-token.sh agent'` (the agents' Argo CD write account), then `scripts/build-grafana-agent-token.sh`. The first Argo CD tokens need the admin kubeconfig: the agent kubeconfig can't write `argocd-secret`, and `argocd --core` then retries forever instead of failing. A weekly timer renews them from that clone, and a new shell says if a renewal failed. `GITHUB_PAT` in `~/.env` is a classic GitHub personal access token created by hand, one per machine, with the `repo` and `read:org` scopes and a 90-day expiry.

The desktop also runs the daily mlzw Renovate triage (`systemctl --user status renovate-triage`), which needs two more hand-made entries in `~/.env`: `TRIAGE_CLAUDE_OAUTH_TOKEN`, from `claude setup-token`, and `GRYPE_REGISTRY_AUTH_AUTHORITY=ghcr.io`, `GRYPE_REGISTRY_AUTH_USERNAME` and `GRYPE_REGISTRY_AUTH_PASSWORD`, a classic GitHub token with only `read:packages`. Both last a year.

Update using the following command:

```sh
python3 scripts/update_flake_lock.py
switch
```

The repository also runs a daily GitHub Action that refreshes `flake.lock`, opens a pull request, builds every host on macOS and Linux, and merges when that passes. If a build fails, it checks smaller groups of sources, merges the ones that pass together and leaves the rest at their current version; the pull request lists those, and the run still ends red because they are behind.

## Agent settings

Commit agent settings and model defaults in the flake. Each `switch` merges them into writable local files, so clients never write into the checkout. Claude runs on every host; the others only on personal hosts. Selecting another model in a client changes only that machine until the next `switch`. To keep the change across rebuilds, edit the corresponding tracked setting.

| Client | Tracked setting | Local file |
| --- | --- | --- |
| Codex | `programs.codex.settings.model` and `model_reasoning_effort` in `home/miguel.nix` | `~/.codex/config.toml` |
| Antigravity | `model` in `home/antigravity/settings.json` | `~/.gemini/antigravity-cli/settings.json` |
| Vibe | `active_model` in `home/vibe/config.toml` | `~/.vibe/config.toml` |
| Claude | `home/claude/settings.json` | `~/.claude/settings.json` |

Every agent runs without permission prompts: Claude in `bypassPermissions`, Codex with `approval_policy = "never"` and full access, Vibe with `auto-approve`, Antigravity with `always-proceed` (its local `ask` rules are dropped) and Copilot (corporate only) with `allow-all`. Each trusts the folders in `lib.autonix.trustedFolders` (home, `/etc/nixos`, `/etc/nix-darwin`) on top of its local trust list. Interactive approvals and migration history stay local. Declared lists replace their local copies, except trusted folders, Antigravity permissions and Vibe migration history, which keep local additions. Removing a declaration can leave its last value on disk, so remove retired settings from the local file too.

Codex, Claude and Antigravity share MCP definitions in `home/common.nix`. Vibe keeps its own editable list.

Agents prefer native tools for same-agent delegation and reviews. For cross-agent work or a detached, resumable CLI conversation, use `agent-run` ([delegation workflow](home/agents/delegation.md), [ADR 0007](docs/adr/0007-native-self-delegation.md)). Each `agent-run` job is saved in the delegate's history and resumed by job id. Sign in to each CLI with your subscription; `agent-run doctor` reports missing CLIs and sign-in status where supported, and Claude runs it at session start.

For a host still using the old checkout links, close the clients and migrate **before pulling** from the main checkout. The script backs up each linked file next to its link, keeps local settings and added approvals, and restores the old tracked files for the pull.

```sh
git fetch origin
git show origin/master:scripts/migrate-agent-settings.sh | bash
git pull --ff-only
switch
```

## VS Code settings

On macOS, `switch` merges `programs.vscode.profiles.default.userSettings` into VS Code's writable `settings.json`. Undeclared local settings stay; declared values win and declared lists replace local ones. Each merge strips comments from the file, and a file that does not parse stops the Home Manager activation. Removing a declaration leaves its last value on disk, so remove it from the local file too. Quit VS Code before a `switch` that changes these settings.

Before rolling back to a generation that links `settings.json` read-only, move `~/Library/Application Support/Code/User/settings.json` aside; otherwise Home Manager refuses to overwrite it.

## pnpm

During `switch`, Home Manager uses the nixpkgs pnpm to install a user-local pnpm 12 if the available version is below 12.16. An update failure warns without blocking activation. The user-local binary takes precedence on `PATH`; project version pins still apply.

Keep registry credentials in `~/.config/pnpm/auth.ini` and any user-level registry routing in `~/.npmrc`. If you already have a local `~/.config/pnpm/config.yaml`, back it up after migrating credentials and routing so Home Manager can link its managed file.

## Linux-like command line

The shell stays zsh, but `home.packages` puts the GNU/Linux userland (coreutils, findutils, grep, sed, awk, tar, util-linux, procps, ...) ahead of Apple's BSD tools in `PATH`, so commands and scripts behave as on a Linux machine and the package list can be shared with a future Linux host. Agents get bash-compatible behavior too: Claude Code runs its commands in nix bash 5, Codex and Antigravity use zsh, which passes unmatched globs through like bash (`NO_NOMATCH`), and Copilot CLI hard-codes `/bin/bash` 3.2. None of the others follow `$SHELL`. Scripts use `#!/usr/bin/env bash`, never `/bin/bash` (3.2).

Where macOS has no Linux counterpart, or its native tool is better, the native one stays:

| Linux | macOS native | Why native |
| --- | --- | --- |
| OpenSSH | `/usr/bin/ssh` | Keychain and security-key (`ssh-keychain.dylib`) integration |
| `nc` (netcat-openbsd) | `/usr/bin/nc` | Already OpenBSD-derived; nixpkgs' netcat-openbsd does not build on darwin |
| `vim`, `xxd` | `/usr/bin/vim`, `/usr/bin/xxd` | Same upstream; `neovim` is the editor |
| `ps`, `top`, `sysctl` | `/bin/ps`, `/usr/bin/top`, `/usr/sbin/sysctl` | Kernel-specific; nixpkgs `procps` links Apple's on darwin (adds GNU `watch`) |
| `ip`, `ss`, `ifconfig` (net-tools) | `/sbin/ifconfig`, `netstat`, `networksetup`, `route` | iproute2 is Linux-only; inetutils' `ifconfig` (first in `PATH`) omits MAC, IPv6 and link status |
| `free`, `lscpu`, `lsblk` | `vm_stat`, `sysctl hw`, `diskutil list` | Linux `/proc` and `/sys` interfaces |
| `strace`, `ldd` | `dtruss`, `otool -L` | Linux syscall and ELF tooling |
| `systemctl`, `journalctl` | `launchctl`, `log show` | systemd vs launchd |
| `useradd`, `chattr`, `locate` | `dscl`/`sysadminctl`, `chflags`, `mdfind` | Platform-specific user, file-flag and index tooling |
| `xdg-open`, `xclip` | `open`, `pbcopy`/`pbpaste` | Desktop integration |

## AI Agent Maintenance

This repository is optimized for maintenance by AI coding assistants. Agents must read the [AGENTS.md](AGENTS.md) file before proposing architectural changes, adding new applications, or making changes to the Nix configuration.
