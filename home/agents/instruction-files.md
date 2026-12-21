# Agent Instruction Files

- The global rules are nix-managed: edit `home/AGENTS.md` (root) and `home/agents/*.md` (these linked files) inside the active nix-darwin worktree. After merging and updating the main checkout (`/etc/nix-darwin`; `/etc/nixos` on NixOS), hand the system switch to the user. Deployed copies (`~/AGENTS.md`, `~/.config/agents/`, and the Claude, Codex, Copilot, and Gemini configs generated from them) are read-only - never edit them.
- Claude-only rules live in `home/claude/CLAUDE.md`, Codex-only rules in `home/codex/AGENTS.md` (appended on personal hosts) and Gemini-only rules in `home/antigravity/GEMINI.md`.
- Shared skills live in `home/skills/<name>/` (linked per skill into `~/.claude/skills` and `~/.agents/skills` from `home/common.nix`, and `~/.gemini/config/skills` from `home/miguel.nix`; a skill's root `evals/` stays in the repo and is filtered out of the deployed copy).
- Use `AGENTS.md` for shared repository instructions; keep agent-specific rules in that agent's instruction file.
- Keep memory and instruction files terse - they are paid as input tokens every turn. Keep the root to what every task needs; put the rest in a linked file with a "read before..." trigger, using absolute `~/` paths so cross-agent includes resolve consistently.
- Coding guidance has one shared source: `home/skills/simple-code/`. Keep the compact default and coding-task pointer in `home/AGENTS.md`, conditional design/examples and language idioms in the skill references, and only host behavior in agent-specific files.
- Before committing a new or changed skill, fetch https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices and review it against that page and its closing checklist; report skipped items. Run evals only when asked.
