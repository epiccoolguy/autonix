# Delegating to other agents

Claude, Codex, Gemini (Antigravity, `agy`), Mistral (Vibe) and GitHub Copilot give you different model families: they catch what you miss in review, and they can implement well-specified slices while you keep the plan. Every one of them can orchestrate the others with `agent-run`. You stay accountable for everything that merges. A delegate does only its brief: no commits, pushes, PRs or further delegation unless the brief says so.

If your brief starts with "You are a delegate", you are a delegate: ignore this file and do only the brief.

## agent-run

```bash
agent-run start <agent>[:<model>] [--deep] --cwd <worktree> [--fallback] -- "<brief>"   # prints a job id
agent-run wait <job>... [--timeout 240]       # results in order, or "running" (exit 124): call again
agent-run start <agent> --resume <job> -- "<follow-up>"   # same conversation
agent-run review --from <you> [--deep] [--base origin/<default>] [--risk "<what to challenge>"]
agent-run list | stop <job> | doctor | gc   # gc forgets jobs finished or dead for 14 days
```

Agents are `claude`, `codex`, `gemini`, `mistral` and `copilot`; each profile enables its own set (`agent-run` with no arguments lists this host's), and every agent runs on its profile's preferred model (`autonix.agentModels`) or else its own default, with its default effort and context. Add `--deep` to `start` or `review` for architecture and design work and for complex or high-risk reviews: it picks the profile's stronger model where one is set. `<agent>:<model>` overrides both. Each job is a saved conversation in that agent's own history; follow-ups always use `--resume <job>`, never a new job. Jobs run detached with every approval granted and on your subscriptions (API-key variables are removed). Start jobs as background or bounded calls and keep working; `wait` blocks for at most its timeout, so never wrap it in your own polling loop. Background jobs count toward the 8-subagent limit.

Keep `wait --timeout` below your shell's own per-call limit.

| Host | Your `--from` | How to wait |
| --- | --- | --- |
| Claude Code | `claude` | `agent-run wait <job> --timeout 3600` as a background Bash command |
| Codex | `codex` | `agent-run wait <job> --timeout 240` with the shell call's timeout above 250 s |
| Antigravity | `gemini` | `agent-run wait <job>` via `run_command`, with a notification timeout above the wait |
| Vibe | `mistral` | `agent-run wait <job> --timeout 240` with `timeout_seconds: 300` (the maximum) |
| Copilot | `copilot` | `agent-run wait <job> --timeout 240` as a detached or long-running shell call |

## Picking the agent

- Codex: reviews, diagnosis, research, and slices needing design judgment. Its model tiers: newest `-sol` for judgment, `-luna` for mechanical work, from `jq -r '[.models[] | select(.visibility=="list") | .slug | select(endswith("-sol"))][0]' ~/.codex/models_cache.json`.
- Claude, Gemini or Mistral: well-specified slices.
- Copilot: the spare when the others are busy or unavailable, and the only agent on Copilot-only hosts.
- Same family as you only when the others are unavailable.

## Delegating implementation

Delegate on your own when a slice of the plan is self-contained, expected to change about 50 lines or more, and you can name its files and a check command up front. Do smaller or cross-cutting edits and judgment calls a brief can't pin down yourself.

- Run slices sequentially in your current worktree and don't edit while one runs. Commit your own changes first (a WIP commit is fine) so `git status` afterwards shows only the delegate's. Run a slice in parallel only in its own worktree (per `~/.config/agents/git.md`, based on `origin/<default branch>`) when it doesn't depend on your unpushed work; you own the merge order.
- Write the brief like this:

<example>
Goal: add a `--json` flag to `cmd/report` that prints the report as JSON.
In scope: cmd/report/main.go, cmd/report/main_test.go. Out of scope: everything else.
Done when: `go test ./cmd/report/...` passes and `report --json` emits valid JSON.
Report what changed and what you could not verify.
</example>

For diagnosis (after two failed fix attempts, or when the root cause stays unclear) and research, say "do not edit files" in the brief and leave your own hypothesis out, so the second opinion stays independent.

## Delegating whole work items

When a session has several independent work items (each its own PR, in its own files), give each to a delegate in its own worktree, running in parallel, and keep the plan, the coordination and the report yourself. Its brief says it owns the work item end to end: implement, run the checks, run `agent-run review` sequentially, open the PR and merge it on green. Include what it cannot see: the owner's words, the repo rules that bite, scope, and who owns neighboring work. Check for a concurrent session working the same items first. Treat its report as a claim: verify the merge and the live state yourself, then clean up its worktree and branches.

## Integrating a slice

1. Treat the delegate's report as a claim. Run `git status` and revert its changes outside the brief's scope; check `git log` and `git reflog` show no new commits and nothing was pushed.
2. Review the diff against the plan and the surrounding code. Fix small issues yourself; send larger ones back with `--resume <job>` - after 2 rounds, take over.
3. Rerun the checks and commit under the usual conventions.

## Reviewing every PR

Before opening or updating any PR, after your own review, run `agent-run review --from <you>` from the worktree. It starts up to three of this host's other agents on their preferred or default models (`--deep` for complex or high-risk changes), each as a resumable job, and moves to a spare agent when one is unavailable. On a host with no other agent (Copilot-only), it starts one fresh conversation of your own agent. Wait for every job it prints.

1. For risky changes (GitOps, auth, secrets, data migrations), add `--risk "<what to challenge>"`.
2. Fix valid findings and rerun the checks. To question a finding, resume that reviewer's job. For each dismissed finding, say why in the PR description; a dismissed P0 or P1 also goes in your final report.
3. Re-review after substantial fixes, at most 2 rounds. Skip it when an update is a pure rebase.
4. Copy each "X skipped: reason" line from `wait` into the PR description. If every reviewer is unavailable, review the diff with a fresh subagent of your own instead.

## When something breaks

Run `agent-run doctor`: it reports missing CLIs, sign-in status where supported, and API-key variables that would bill per token. Copilot sign-in is checked when a job runs because its CLI has no non-interactive sign-in status command.
