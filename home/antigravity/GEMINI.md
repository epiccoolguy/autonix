# Antigravity Customization

- **MCP Configuration:** Never mutate `~/.gemini/config/mcp_config.json` or add servers through the UI directly. Update the shared servers in `home/common.nix` or `antigravityMcpBase` in `home/miguel.nix`, then run `switch` (also rerun `switch` after rotating `GITHUB_PAT` in `~/.env`).
- **Settings & Permissions:** `~/.gemini/antigravity-cli/settings.json` is a local writable file; `switch` merges managed settings (`model`, UI defaults, `toolPermission: always-proceed`, shared `trustedWorkspaces`) from `home/antigravity/settings.json` and `home/miguel.nix`, drops `ask` rules so nothing prompts, and keeps local trust, allow and deny rules per-machine. Commit intended setting changes there and run `switch`.
- **Worktrees:** Create agent Git worktrees under `.gemini/worktrees/` in the main checkout; never use another agent's worktree directory.
- **Subagents:** At most 8 per task, all of which may run at once. Use the `research` subagent for broad multi-file survey or external searches that would clutter context; perform targeted single-file lookups directly.
- **Delegation:** Before planning multi-step implementation or opening or updating a PR, read `~/.config/agents/delegation.md`; your `agent-run --from` name is `gemini`. A brief that starts with "You are a delegate" overrides it: do only the brief.
- **Artifacts:** Keep plans and summaries inline by default. Create artifacts only for extensive reports or persistent multi-step plans requested for review; keep them terse and focused.
- **Browsing:** Use built-in web tools (`search_web` in CLI; `read_url_content` where available) for static documentation and public web pages. For interactive sessions, logins, or browser UI testing, recommend the `/browser` workflow.
