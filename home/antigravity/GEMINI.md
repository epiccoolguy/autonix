# Global Instructions

@~/AGENTS.md

## Antigravity Customization

- **MCP Configuration:** Never mutate the active MCP settings at `~/.gemini/config/mcp_config.json` or through the UI directly. Instead, add or update the MCP server definition in the repository's base template at `home/antigravity/mcp_config.json` in the main checkout (`/etc/nix-darwin`; `/etc/nixos` on NixOS), then run a system switch to regenerate the config.
- **Settings & Permissions:** Runtime settings are not synced to the repository automatically. Keep managed settings in the repository's `home/antigravity/settings.json`.
- **Worktrees:** Create agent Git worktrees under `.gemini/worktrees/` in the main checkout; never use another agent's worktree directory.
- **Subagents:** At most 8 per task, all of which may run at once. Use the `research` subagent for broad multi-file survey or external searches that would clutter context; perform targeted single-file lookups directly.
- **Artifacts:** Keep plans and summaries inline by default. Create artifacts only for extensive reports or persistent multi-step plans requested for review; keep them terse and focused.
- **Browsing:** Use `read_url_content` for static documentation and public web pages. For interactive sessions, logins, or browser UI testing, recommend the `/browser` workflow.

