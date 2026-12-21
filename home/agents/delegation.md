# Working with Codex, Mistral Vibe, Gemini and Claude

Codex, Mistral Vibe and Gemini (through the Antigravity CLI, `agy`) are different model families: they catch what you miss in review, and they can implement well-specified slices while you keep the plan. You stay accountable for everything that merges - none of them may commit, push, or touch git, GitOps, the cluster, secrets, or sudo.

## Picking the agent and model

For Codex, always pass `--model` with the newest model of the tier (the cache lists newest first):

```bash
jq -r '[.models[] | select(.visibility=="list") | .slug | select(endswith("-sol"))][0]' ~/.codex/models_cache.json
```

Swap `-sol` for `-luna` for the Luna tier. Vibe has no per-call model: it runs `active_model` from `~/.vibe/config.toml` (managed in `home/vibe/config.toml`; unset means Vibe's default), so leave `--model` out of its briefs. Gemini pins a Gemini model itself (Carbon for reviews, Neon for tasks; `agy-run.sh models` lists them), so pass `--model` only to override it.

- Codex Sol: reviews, diagnosis, research, and slices needing design judgment.
- Codex Luna, Mistral or Gemini: well-specified slices. Use Mistral or Gemini for slices that fit one run (about 9 minutes, then `--resume`) and whose check only builds and tests locally.

## Delegating implementation

Delegate on your own when a slice of the plan is self-contained, expected to change about 50 lines or more, and you can name its files and a check command up front. Do smaller or cross-cutting edits and judgment calls a brief can't pin down yourself.

- Run it through the `codex:codex-rescue`, `mistral:mistral-rescue` or `gemini:gemini-rescue` subagent, sequentially in your current worktree, and don't edit while it runs. Commit your own changes first (a WIP commit is fine) so `git status` afterwards shows only the delegate's. Run a slice in parallel (its own `isolation: "worktree"`, based on `origin/<default branch>`) only when it doesn't depend on your unpushed work; you own the merge order.
- Start each new slice with `--fresh`; follow-ups on the same slice use `--resume`. Without either, the subagent may continue the previous thread. A Vibe or agy run that stops at its time limit says so; continue it with `--resume`.
- Mistral write runs have no sandbox and auto-approve every tool call, so "do not commit" is only a request. Keep its slices off anything that deploys, reaches the network, or reads secrets.
- Gemini write runs get a command allow list of read commands and local build and test tools, so it cannot call network, cluster or git-write commands itself. That is a policy, not isolation: the build tools run repository code with your access, and its file tools can write outside the repository. Give it the same slices as Mistral.
- Write the brief like this; for Mistral and Gemini, drop `--model gpt-6-luna` from the first line:

<example>
--fresh --model gpt-6-luna
Goal: add a `--json` flag to `cmd/report` that prints the report as JSON.
In scope: cmd/report/main.go, cmd/report/main_test.go. Out of scope: everything else.
Done when: `go test ./cmd/report/...` passes and `report --json` emits valid JSON.
Do not commit. Report what changed and what you could not verify.
</example>

For diagnosis (after two failed fix attempts, or when the root cause stays unclear after investigating) and research, run read-only (Codex on Sol, Mistral or Gemini with `--read-only`) and leave your own hypothesis out of the brief, so the second opinion stays independent.

## Delegating whole work items

When a session has several independent work items (each its own PR, in its own files), give each to a `general-purpose` Claude subagent with `isolation: "worktree"`, running in parallel, and keep the plan, the coordination and the report yourself. Unlike Codex, Mistral and Gemini slices, these subagents carry a work item end to end: they implement, run the checks, run the Codex, Mistral and Gemini reviews, open the PR, merge it on green and verify it live, under the repo's rules.

- Write the brief as for a slice, plus everything the agent cannot see: the owner's words, the repo rules that bite (identity script, commit trailer, rebase before the first push, no force-push), what is in and out of scope, which other agent or session owns neighboring work, and the report you want back.
- Tell it to run its Codex, Mistral and Gemini reviews sequentially, not in parallel, so a laptop running several agents is not overloaded.
- Never hand an agent a step that acts as the owner's account; an owner-account action is the main session's, on the owner's direct instruction.
- Check for a concurrent session (a scheduled triage run, another agent) working the same items before delegating, and tell each agent what the other owns.
- Treat its report as a claim: verify the merge and the live state yourself before reporting it, then remove its worktree and branches once its PRs are merged.

## Integrating a slice

1. Treat the delegate's report as a claim. Run `git status` and revert its new or changed files outside the brief's scope. After a Mistral or Gemini slice, also check `git log` and `git reflog` show no new commits, and nothing was pushed.
2. Review the diff against the plan and the surrounding code. Fix small issues yourself; send larger ones back with `--resume` - after 2 rounds, take over.
3. Rerun the checks and commit under the usual conventions. Large diffs also go through `code-reviewer`.

## Reviewing every PR

Before opening or updating any PR, after your own review:

1. From the worktree, run all three reviews in parallel as background Bash commands (reviews can outlast the foreground timeout, and `--background` gives Mistral and Gemini 30 minutes; the `/codex:*`, `/mistral:*` and `/gemini:*` review commands are user-only):
   ```bash
   node ~/.claude/skills/codex/scripts/codex-companion.mjs review --base origin/<default branch> --model <Sol> --wait
   bash ~/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh review --background --base origin/<default branch>
   bash ~/.claude/plugins/marketplaces/gemini-plugin-cc/plugins/gemini/scripts/agy-run.sh review --background --base origin/<default branch>
   ```
   Run each as its own background Bash command: it reports when it ends, so never chain them or wait on one with a polling loop (`pgrep`, `sleep`).
   The Mistral and Gemini scripts come from the plugin marketplaces, not nix; if a path is gone, find `vibe-run.sh` or `agy-run.sh` under `~/.claude/plugins`.
2. For risky changes (GitOps, auth, secrets, data migrations), also run `adversarial-review` on all three: Codex with the same flags plus a sentence on what to challenge, Mistral and Gemini with `--background --base` and that sentence as one quoted argument.
3. Fix valid findings and rerun the checks. For each dismissed finding, say why in the PR description; a dismissed P0 or P1 also goes in your final report to the user.
4. Re-review after substantial fixes, at most 2 rounds. Skip the re-review when an update is a pure rebase with no content change.

## When one is unavailable

On a usage limit, auth failure, or outage, don't wait or retry: give its slices to another or implement them yourself, and note "<Codex|Mistral|Gemini> review skipped: <reason>" in the PR description. If all three are unavailable, review the PR with `code-reviewer` instead.

## From Antigravity (agy)

The same delegation rules, slice threshold, brief format, verification steps, and fallback policy apply when orchestrating from `agy`, substituting `agy`'s tools for Claude Code's:

- **Implementation slices:** Run `node ~/.claude/skills/codex/scripts/codex-companion.mjs task ...` or `bash ~/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh task ...` via `run_command` (same `--fresh` / `--resume` and `--read-only` flags). For same-family Gemini slices, run `bash ~/.claude/plugins/marketplaces/gemini-plugin-cc/plugins/gemini/scripts/agy-run.sh task ...` to keep the narrow allow list; `invoke_subagent` inherits the parent session's global permissions and MCP access.
- **Whole work items:** Use `invoke_subagent` with `Workspace: "branch"` or `"share"`.
- **PR reviews:** Run Codex, Mistral Vibe, and Claude in parallel as separate `run_command` calls (set `NotificationTimeoutSeconds`, never poll):
  ```bash
  node ~/.claude/skills/codex/scripts/codex-companion.mjs review --base origin/<default branch> --model <Sol> --wait
  bash ~/.claude/plugins/marketplaces/mistral-plugin-cc/plugins/mistral/scripts/vibe-run.sh review --base origin/<default branch>
  claude -p "Review the branch diff against origin/<default branch> (git diff origin/<default branch>...HEAD). Report bugs, regressions, and design issues only. Do not edit files or commit." --allowedTools "Bash(git diff:*) Bash(git log:*) Bash(git show:*) Bash(git status:*) Read Grep Glob"
  ```
  For risky changes, also run `adversarial-review` on Codex and Mistral Vibe and ask Claude to challenge the specific risk.
- **Broker cleanup:** `agy` has no `ExitWorktree` hook for `codex-broker-gc.sh`; run `~/.claude/codex-broker-gc.sh` after removing a worktree.
- **Fallback:** If a reviewer is unavailable, note `<Codex|Mistral|Claude> review skipped: <reason>` in the PR description. If all three are unavailable, review with a read-only `research` subagent.
