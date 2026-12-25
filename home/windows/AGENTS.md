
# This machine: native Windows

You run natively on Windows on Miguels-Desktop, not in its NixOS-WSL. Where the rules above assume otherwise, this section wins.

- Claude and Git run bash from Git for Windows; Codex, Antigravity and Vibe use PowerShell 5.1. There is no Nix, `switch`, `docker`, `agent-run` or mlzw MCP server here, so skip delegation steps that need `agent-run`.
- Work here only on what needs Windows, such as Microsoft Access and Office automation. Everything else belongs in NixOS-WSL (`wsl -d NixOS`), which has the full toolchain.
- These files, the agent settings and the CLIs are deployed from autonix (`/etc/nixos` in WSL: `home/windows.nix`, `windows/`) by `switch`. Change them there; copies here are overwritten.
- Never open or change an original database or document: work on a copy. Close Office processes you start over COM, also after an error.
