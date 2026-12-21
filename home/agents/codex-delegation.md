# Delegation from Codex

Read `~/.config/agents/delegation.md` for the shared slice threshold, brief, integration checks, review rounds and fallback policy. Use the following tools and reviewers in place of the other hosts' instructions. Keep planning, verification and the final report in the main session.

## Implementation

- For a qualifying slice, spawn a native Codex subagent or use one of the external runners below. Use Sol for design judgment, diagnosis and research, Luna for mechanical work. Pick the latest available model in that tier. Give it a fresh context and the brief, including its worktree path. Send follow-ups to the same agent.
- For well-specified local work you can also run Gemini or Mistral directly. Use the scripts below with `task --fresh --write "<brief>"` in place of the review arguments. Use `--read-only` for diagnosis or research. Replace `--fresh` with `--resume` only for the same slice in that worktree, always repeating the mode. Tell each runner to do only the brief without further delegation. Use Vibe only on trusted code. It defaults to write on resume and auto-approves Bash even for read-only requests.
- Use one writer per worktree. For parallel independent work, follow `~/.config/agents/parallel-sessions.md` and create separate worktrees per `~/.config/agents/git.md` before spawning. Give each independent PR to a native Codex subagent explicitly assigned the whole work item, including checks, sequential reviews, merge and live verification. Keep dependent work in sequence.

## Before opening or updating a PR

After your own review, commit the intended changes, fetch origin and resolve the PR base (normally `origin/HEAD`) to a commit. Substitute that literal SHA for `BASE_SHA` and use the absolute paths below so the command approvals match. Run the three commands in parallel from the worktree root, or sequentially inside a delegated work item. Wait for all results before changing the branch.

```bash
bash /Users/miguel/.codex/claude-review.sh BASE_SHA
bash /Users/miguel/.claude/plugins/marketplaces/gemini-plugin-cc/plugins/gemini/scripts/agy-run.sh review --background --base BASE_SHA
bash /Users/miguel/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh review --background --base BASE_SHA
```

For risky changes also challenge a specific failure scenario. Pass it as the second argument to Claude and as the final quoted argument to Gemini and Vibe with `adversarial-review` replacing `review`.

Treat incomplete or failed runs as skipped reviews and record the reviewer and reason in the PR. If all three are unavailable, the main session spawns a fresh Codex subagent for a findings-only review. A whole-work-item delegate returns the branch to the main session for that fallback before merging. Verify findings, rerun checks and follow the shared rules for dismissals and re-review.
