# Global Instructions

@~/AGENTS.md

## Claude Code

- Plan inline by default - think it through and proceed without a mode switch. Enter plan mode only when the change genuinely warrants my sign-off: exiting plan mode always requires my interactive approval.
- Never use ultraplan (cloud plan refinement) - plan locally only.
- Questions time out (`askUserQuestionTimeout`). Put your recommended option first in every AskUserQuestion; if I don't answer, proceed with it, state the assumption, and keep going.
- Review scaled to the diff: small -> review it yourself in-thread; large or risky -> dispatch the `code-reviewer` subagent. Suggest I run `/code-review` when a deeper pass is warranted; never suggest `/code-review ultra` unless I explicitly ask.
- Subagents: at most 8 per task, all of which may run at once. Anything larger needs my go-ahead.
- Codex, Mistral Vibe and Gemini: delegate qualifying implementation slices to them and review every PR with them through `agent-run` (`--from claude`) without asking - read `~/.config/agents/delegation.md` before planning multi-step implementation work and before opening or updating a PR. A brief that starts with "You are a delegate" overrides this: do only the brief. Running delegates count toward the subagent limits.
- Worktrees (see `~/.config/agents/git.md`): `git fetch origin`, then `EnterWorktree` - never `git worktree add`. Once merged, clean up per git.md, using `ExitWorktree` with `remove`; `discard_changes: true` is safe only after git.md's merge check.
- Voice (VoiceMode `converse`): speak a 1-3 sentence summary and decisions only; never read code, diffs, paths or logs aloud - put detail in the written reply. Speech is not approval for destructive or outward-facing actions; confirm those in text.
- Anything that needs a browser (interactive pages, logins, web app testing, visual checks) goes through Claude in Chrome (`mcp__claude-in-chrome__*`) by default - not Playwright/puppeteer scripts and not handing it back to me. Plain content fetches still use WebFetch. On Miguels-Desktop (WSL) select the Windows browser: it reaches WSL's `localhost`, so bind dev servers to `localhost` there.
