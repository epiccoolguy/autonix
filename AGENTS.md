# Agent Instructions

## Profiles

Every app and setting belongs to exactly one profile: `common` (all machines), `AS33AI` (corporate), or `miguel` (personal).

Add new apps to `common` unless they're corporate-banned (-> `miguel`) or corporate-only (-> `AS33AI`). Never put work VPNs or monitoring tools in `miguel`.

Never build or run `AS33AI`-only tools (e.g. Sonar) on a personal host, not even ad hoc with `nix build`, `nix run` or `nix shell`. When reviewing corporate changes there, use docs and `nix eval`, and report runtime checks as skipped.

Install via nix by default. Use Homebrew casks for GUI apps and fast-moving tools such as agent CLIs, where nixpkgs lags; `brews` only for formulae missing from nixpkgs. On NixOS (`nixos/`), agent CLIs come from the `llm-agents` input instead.

## Hosts

macOS hosts are `darwinConfigurations` (`darwin/<profile>.nix`); the Windows desktop is `nixosConfigurations.Miguels-Desktop` on NixOS-WSL (`nixos/<profile>.nix`, bootstrapped by `install.ps1`). Both share `home/`, so guard macOS-only settings with `pkgs.stdenv.hostPlatform.isDarwin`.

## Decisions

Cross-cutting decisions are recorded in `docs/adr/`; read the matching record before changing what it covers.

## Commands

- Apply merged changes yourself: check the main checkout (`/etc/nix-darwin` on macOS, `/etc/nixos` on NixOS: each rebuild tool's default) is clean and on `master` (`git -C <it> status`; if not, stop and tell me), `pull --ff-only` it, then run `switch` with no arguments if `sudo -n true` succeeds; otherwise hand `switch` to me. It activates whatever that checkout holds, as root. It builds that checkout, not the one you work in.
- Don't run `nix flake update` unprompted; a daily workflow bumps inputs.
