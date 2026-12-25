# 0009. Coding agents on native Windows

Status: accepted

## Context

Work on Microsoft Access applications needs Windows itself: Access automation over COM, and Claude's computer use, which exists on macOS and Windows but not in WSL. The agents ran only inside NixOS-WSL (ADR 0002). The Windows side must be as reproducible as the hosts: versions and settings come from this repo, never from hand-made changes.

## Decision

```mermaid
flowchart LR
    F[flake.lock] -->|versions| U[windows/update-lock.sh]
    U -->|URL + SHA-256| L[windows/lock.json]
    S[switch] --> I[switch-windows]
    H[home/ settings, instructions, skills] -->|rendered by Nix| I
    L --> I
    I -->|copy, merge, verify, unpack, PATH| P[Windows profile]
```

- `home/windows.nix`, imported only by Miguels-Desktop, derives the Windows settings and instructions from the ones NixOS uses; `switch-windows` copies them to `C:\Users\migue`. Local settings survive the merge, as on the other hosts. `home/windows/AGENTS.md` adds what differs there.
- `switch` runs `switch-windows` last, outside the NixOS activation, so trouble on Windows can't fail the rebuild. It installs Claude, Codex, Antigravity, Vibe and the Git, gh and uv they need. `windows/lock.json` pins each at the version `flake.lock` gives NixOS, by SHA-256; the daily update refreshes both files.
- Each version has its own directory under `~\.local\share\autonix\<tool>`, with a `current` junction on `PATH`, because Windows can't replace a running program. It needs no administrator rights. Self-updaters are off, and an `.exe` that changed anyway is replaced by the pinned one.
- Vibe comes from PyPI through uv, with its Python version pinned in `lock.json` and every package pinned by hash in `windows/vibe-requirements.txt`.
- Left out: MCP servers, Claude plugins and hooks, and `agent-run`. They need Nix paths, bash tooling or mlzw credentials, and the work that uses them stays in WSL.
- Sign-ins are separate from WSL's, as on every machine (ADR 0002).

## Alternatives

- WinGet Configuration: declarative, but its Vibe is a major version behind, the others run ahead of or behind NixOS, and nothing would bump pinned versions.
- Each vendor's installer: always the latest version, with a self-updater, so not reproducible.
- Building the Windows tools as Nix derivations: adds over 1 GB to the system closure, CI and every generation, for files that are copied out anyway.

## Consequences

- The update job trusts a new version's first download and pins its hash, as the flake inputs themselves do; the hash protects every later install.
- A Windows build that lags its release keeps its previous pin, with a warning in the update job, so it can't block updates for the other hosts.
- The agents run without permission prompts there too, with the Windows user's full access to files and network shares. Work on copies of data.
- Removing a tool or setting from the repo leaves its last copy on Windows.
