# 0002. Windows desktop as a NixOS-WSL host

Status: accepted (prototype verified in #276)

## Context

The MacBook Air runs out of memory and CPU for the mlzw stack (local clusters, container builds) alongside several agent sessions. A Windows 11 desktop on the same hp network has the capacity, and it should be managed from this flake like the Macs.

Findings (2026-12):

- No nix-darwin equivalent manages the Windows host itself; native Nix on Windows is experimental. WinGet Configuration is the closest declarative tool for the Windows side.
- NixOS-WSL (2611.7.3) runs NixOS with native systemd under WSL2, so system services, users and sysctls come from the flake. Debian or Ubuntu plus Nix would manage only the user environment.
- WSL2 is roughly 13% slower than bare metal; repositories on `/mnt/c` (9P) are 30-50x slower on small-file work, so everything lives on the distro's ext4.
- WSL stops a distro shortly after its last process exits; memory defaults to 50% of RAM; only VHDs created after `sparseVhd=true` give space back. `/` mounts with `discard`, so deleted files free space on C: at once; `fstrim.timer` never runs, because systemd counts WSL as a container.
- Prebuilt vendor binaries (VS Code and Zed remote servers) need `nix-ld` on NixOS. Claude Code and Codex sandbox with bubblewrap, which works in WSL2.
- Claude in Chrome works from WSL: a session there drives the Windows Chrome, and with mirrored networking that Chrome reaches WSL's `localhost` servers. Only when started with `claude --chrome`: the `/chrome` setup refuses WSL, so it can't be enabled by default.
- numtide/llm-agents.nix packages claude-code, codex, antigravity-cli, mistral-vibe and copilot-cli daily with a binary cache; its claude-code matched the Homebrew cask's version, ahead of nixpkgs.

## Decision

- Host `Miguels-Desktop` (Windows computer name, NixOS hostname and `nixosConfigurations` attribute) runs NixOS-WSL with profile `miguel` (`nixos/miguel.nix` importing `nixos/common.nix`) and shares `home/` with the Macs; macOS-only settings are guarded with `pkgs.stdenv.hostPlatform.isDarwin`.
- The user's home is `/Users/miguel`, as on macOS, because the shared agent configs hard-code it.
- The repo is cloned to `/etc/nixos`, `nixos-rebuild`'s default flake location, as `/etc/nix-darwin` is `darwin-rebuild`'s; `switch` runs `nixos-rebuild` without `--flake`. Home Manager picks the out-of-store symlinks' repo path by platform.
- Agent CLIs come from the `llm-agents` input, pinned in `flake.lock` and bumped by the daily update; its cache is configured system-wide.
- Docker runs rootful and natively (kind supports it best); the Mac keeps podman.
- Access: Remote Control for Claude sessions, started on demand from a session (`claude remote-control` or `/remote-control`) as on the Mac; `sshd` (keys only, the Mac's Secure Enclave key) over the hp LAN or VPN for everything else. No Tailscale and no RDP.
- Each machine signs in separately (`gh`, agents, `~/.env` tokens); no credentials are copied. Git uses HTTPS through `gh`.
- The daily Renovate triage runs on the desktop at 05:00; the Mac's 10:00 job is the fallback, and mlzw-infra's `scripts/triage-run.sh` keeps them from both running (mlzw-infra decision 0021). The desktop also starts the mlzw repos' `auto-promote` every 10 minutes, until mlzw-infra's in-cluster dispatcher does (decision 0068 there). Other scheduled jobs stay on the Mac. Per-machine credentials are the exception: each machine renews its own agent tokens weekly. (Amended 2026-12-24; before, the triage ran on the Mac only.)
- `install.ps1` bootstraps the Windows side idempotently: computer name, WSL, `windows/configuration.winget`, `.wslconfig` (mirrored networking, half the RAM and logical processors so the rest stays with Windows, sparse VHD, idle cache reclaim with `dropcache`: `gradual` breaks a Docker daemon running as a service in WSL), the NixOS-WSL image (pinned by SHA-256), the first build, a Hyper-V firewall rule admitting only ssh (TCP 22) from private ranges, and a boot-time keep-alive task.
- `disk-guard` checks C: every minute. Below 50 GB free it warns with a Windows notification and prunes unused anonymous Docker volumes and build cache; if that leaves less than 20 GB, it stops Docker, which then stays off until started by hand (`sudo systemctl start docker`). When C: is full, Windows detaches the virtual disks and NixOS dies, while `df` inside NixOS still shows free space. A partition for WSL alone would separate the two fully, at the cost of repartitioning C:; revisit if the guard falls short. (Added 2026-12-27, after leaked Docker test volumes filled C: in 18 hours.)
- CI builds the NixOS host on Linux alongside the macOS hosts, so the auto-merged daily update cannot break it unnoticed.

## Alternatives

- Debian/Ubuntu WSL with Nix and standalone Home Manager: no `nix-ld` needed, but services, users and sysctls stay imperative.
- Hyper-V NixOS VM: own kernel and modules, runs without a Windows sign-in; loses WSL's memory reclaim and interop. Revisit if a CNI needs kernel modules WSL lacks or the keep-alive task proves unreliable.
- Dual-boot NixOS: best performance, but Windows is unavailable while it runs.
- Vendor installers with `nix-ld`: as fresh as the casks but unpinned and outside the flake.

## Consequences

- Browser checks on the desktop run in its own Windows Chrome through Claude in Chrome, against dev servers on `localhost`; dev servers bind to `localhost`. As a workaround for `/chrome` refusing WSL, interactive shells on the desktop add `--chrome` when `claude` runs with no arguments or options first; a prompt or subcommand as the first argument runs unchanged, since telling them apart would need a subcommand list that goes stale.
- The Hyper-V firewall admits only ssh (TCP 22) from private ranges; dev servers and docker-published ports (databases, the kind API) are not reachable from the LAN or VPN, even when bound to all interfaces. Anything else that must be reachable gets its own narrow rule in `install.ps1`.
- mDNS also answers `Miguels-Desktop.local` with the PC's global IPv6 addresses, which the firewall does not admit (the prefix is ISP-assigned), so ssh clients use IPv4 for this host (`AddressFamily inet` on the Mac).
- The 1Password CLI (`op.exe`, used by `op` and `mlzw-admin` in WSL) is installed by hand from a non-admin PowerShell: it is a per-user winget package, and the elevated bootstrap fails on it with `APPINSTALLER_CLI_ERROR_ADMIN_CONTEXT_ACTION_PROHIBITED`. The 1Password app's Settings > Developer > "Integrate with 1Password CLI" is also turned on by hand; until then `op` finds no account. So is "Use the SSH agent" there (`install.ps1` keeps Windows' own OpenSSH Authentication Agent disabled, so 1Password owns its pipe): a user service bridges its named pipe into WSL (socat and npiperelay), so ssh to the mlzw nodes uses the 1Password SSH agent with approval per use, as on the Mac. Its approval prompt shows on the desktop's screen, also for `op` run over ssh.
- As on the Mac, `/etc/nixos` is the single autonix checkout, the one `switch` builds; sessions work in worktrees, and other repos live under `~/github.com/<owner>/<repo>`. No Remote Control service: it refuses a folder an interactive session already serves, so sessions start Remote Control on demand instead.
- Desktops set up before the move to `/etc/nixos` rerun `install.ps1` rather than `switch`: it moves the checkout before building, and `switch` refuses to run until it has. Generations from before the move point at `/etc/nix-darwin` and break if rolled back to.
- The prototype (#276) verified the S4U keep-alive task (ssh works after a reboot before sign-in), on-demand Remote Control (connected through 30+ idle minutes), and `op` inside WSL through the Windows 1Password app. Image paste does not cross ssh: use the Remote Control session in the Claude app, or copy the file over and paste its path.
