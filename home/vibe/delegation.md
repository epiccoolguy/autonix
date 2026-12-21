# Delegating from Mistral Vibe

Use `~/.config/agents/delegation.md` for the slice threshold, model tiers, brief format, integration checks and fallback policy. This file maps that policy to Vibe's tools. It applies to the interactive main session; a headless delegate performs only its assigned brief and never delegates again.

Codex and agy are independent model families. A headless Vibe delegate uses the same family as the main session, so its review is a fresh-context pass, not an independent-family review. At most 8 delegations may run per task.

Every `DELEGATE_BRIEF` must start with this sentence, so the child does not have to infer that it is headless:

> You are a headless delegate. Perform only this assigned brief and do not start another delegate, review, or session.

## Implementation slices

- Start each slice with the session's background-process interface, not a foreground bash call. Use `process.start` and `process.output` when the process namespace is available; on managed-shell sessions, use `bash` with `background: true` and `bash_output`. Vibe caps foreground shell calls at 300 seconds. The agy and Mistral task wrappers also cap a run near 560 seconds. Record the process or session ID and output cursor, do not edit the same worktree while it runs, and collect the result with `process.output` and `wait` notifications, or `bash_output` on managed-shell sessions.
- Pass the brief through the background call's environment as `DELEGATE_BRIEF` and reference `"$DELEGATE_BRIEF"` in the command, keeping it one argument without shell interpolation. Set `cwd` to the selected worktree instead of prefixing `cd`.
- Commands for a new implementation slice:
  ```bash
  node /Users/miguel/.vibe/delegates/codex/scripts/codex-companion.mjs task --write --fresh --model <tier> "$DELEGATE_BRIEF"
  bash /Users/miguel/.claude/plugins/marketplaces/gemini-plugin-cc/plugins/gemini/scripts/agy-run.sh task --write --fresh -- "$DELEGATE_BRIEF"
  bash /Users/miguel/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh task --write --fresh "$DELEGATE_BRIEF"
  ```
- For read-only diagnosis or research, omit `--write` for Codex and use `--read-only` for agy and Mistral. Replace `--fresh` with `--resume` only for a follow-up on the same slice. Follow the shared model tiers; the Mistral wrapper currently ignores `--model` and `--effort` and uses `active_model` from `~/.vibe/config.toml`.
- The Codex companion is linked from the pinned flake input. The agy and Mistral wrappers remain marketplace-owned; if a path is missing, treat that delegate as unavailable under the shared fallback policy.
- Run slices sequentially in the current worktree by default. Run independent slices in parallel only in separate worktrees created according to `~/.config/agents/git.md`, based on `origin/<default branch>` when they do not depend on unpushed work. The main session owns merge order.
- Keep whole work items, PR creation, merging and deployment in the main session. No forwarding subagent profiles are needed.

## Reviewing every PR

After your own review and before opening or updating a PR, start all three read-only task runs in parallel. Use task mode rather than the dedicated review subcommands so the explicit headless guard travels in the brief. Along with that guard, `DELEGATE_BRIEF` names the branch base or working-tree target and asks for findings only, most severe first, with `file:line`, severity, the defect and a concrete failure scenario. Use one background process per command:

```bash
node /Users/miguel/.vibe/delegates/codex/scripts/codex-companion.mjs task --fresh --model <Sol> "$DELEGATE_BRIEF"
bash /Users/miguel/.claude/plugins/marketplaces/gemini-plugin-cc/plugins/gemini/scripts/agy-run.sh task --read-only --fresh -- "$DELEGATE_BRIEF"
bash /Users/miguel/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh task --read-only --fresh "$DELEGATE_BRIEF"
```

- Codex is read-only when `--write` is absent. The background interface avoids Vibe's 300-second foreground cap. The agy and Mistral task wrappers cap a run near 560 seconds; resume a limited run with `--resume`.
- Record each process or session ID and output cursor and continue independent work. Do not chain the commands or poll with `pgrep` and `sleep`; collect them with `process.output` and `wait` notifications, or `bash_output` on managed-shell sessions.
- For uncommitted changes, the brief names the working-tree diff. For risky changes, it asks the reviewer to challenge the specific risk.
- Fix valid findings and rerun the checks. Re-review substantial fixes at most twice. Record why each finding was dismissed in the PR description; report dismissed P0/P1 findings in the final response.
- If a reviewer is unavailable, note `<Codex|agy|Mistral> review skipped: <reason>` in the PR description and follow the shared fallback policy.

## Integrating a slice

Follow the shared integration policy. Treat the delegate's report as a claim: inspect status and diff, revert out-of-scope changes, check log and reflog for unexpected commits or pushes, rerun the checks, and commit as the main session. Stop review processes you started and clean up worktrees according to `~/.config/agents/git.md`.
