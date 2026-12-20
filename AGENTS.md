# Agent Instructions

## Profiles

Every app and setting belongs to exactly one profile: `common` (all machines), `AS33AI` (corporate), `miguel` (personal), or `test` (VM testing).

Add new apps to `common` unless they're corporate-banned (-> `miguel`) or corporate-only (-> `AS33AI`). Never put work VPNs or monitoring tools in `miguel`.

Install via nix by default. Use Homebrew casks for GUI apps and fast-moving tools such as agent CLIs, where nixpkgs lags; `brews` only for formulae missing from nixpkgs. On NixOS (`nixos/`), agent CLIs come from the `llm-agents` input instead.

## Hosts

macOS hosts are `darwinConfigurations` (`darwin/<profile>.nix`); the Windows desktop is `nixosConfigurations.Miguels-Desktop` on NixOS-WSL (`nixos/<profile>.nix`, bootstrapped by `install.ps1`). Both share `home/`, so guard macOS-only settings with `pkgs.stdenv.hostPlatform.isDarwin`.

## Decisions

Cross-cutting decisions are recorded in `docs/adr/`; read the matching record before changing what it covers.

## Commands

- Applying (`switch`: `darwin-rebuild` on macOS, `nixos-rebuild` on NixOS) needs sudo - hand it to me.
- `switch` builds the main checkout (`/etc/nix-darwin` on macOS, `/etc/nixos` on NixOS: each rebuild tool's default), not the checkout you work in: after a merge, `git -C` it `pull --ff-only` before handing it over. On the desktop, Remote Control sessions start from a separate clone.
- Don't run `nix flake update` unprompted; a daily workflow bumps inputs.
