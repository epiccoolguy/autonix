# 0005. One launcher for cross-agent delegation

Status: accepted. Supersedes [0004](0004-vibe-delegation.md). The same-agent routing policy is amended by [0007](0007-native-self-delegation.md).

## Context

Claude, Codex, Antigravity and Vibe each had their own delegation doc and runners (Claude's rescue subagents, Codex's `claude-review.sh` and execpolicy approvals, an agy section in the shared doc, Vibe's background-process recipe). The paths disagreed on reviewers, recursion guards and conversations: reviews were often ephemeral, resumes picked "the latest" conversation in a worktree, and Vibe's CLI shell (300 s cap, no background mode) could not run its documented recipe. The owner wants every agent to work unrestricted, without prompts, on subscriptions.

## Decision

- One script, `agent-run`, is the only way an agent starts another: `start`, `wait`, `review`, `list`, `stop`, `doctor`. Every host follows one shared `home/agents/delegation.md`; host files only name their `--from` agent.
- Delegates run unrestricted: every CLI starts with its approvals bypassed. The only guard is a "You are a delegate" line at the top of each brief, which every host's instructions honour, so delegation does not recurse.
- Every job is a saved conversation. Claude and Vibe get a pre-assigned session id; Codex and agy ids are read from their first output events and saved before the run ends. `--resume <job>` continues exactly that conversation.
- Jobs run detached in their own process group; `wait` blocks for a bounded time, so the same workflow fits Vibe's 300-second shell, Claude's background commands and agy's `run_command`.
- `review --from <self>` starts up to three of the host's other agents (or one fresh conversation of its own agent when there are none); an unavailable agent (usage limit, sign-in, a model the account lacks) falls back to a spare agent and the skip is recorded.
- Agents run on subscriptions: `agent-run` removes API-key variables from delegates and `doctor` warns when one is set.

```mermaid
sequenceDiagram
    participant M as Main session (any agent)
    participant A as agent-run
    participant D as Delegate CLI
    M->>A: start <agent> -- brief
    A->>D: detached run, marker + brief, approvals bypassed
    D-->>A: session id (saved at once), answer
    M->>A: wait <job> (bounded)
    A-->>M: answer, conversation id
    M->>A: start <agent> --resume <job> -- follow-up
```

## Alternatives

- Per-host runners (the previous state): four recipes drifting apart, no shared tests.
- The marketplace plugin runners (`agy-run.sh`, `vibe-run.sh`, the Codex companion): they keep read-only allow lists, ephemeral reviews and "last session per repo" resumes, all of which conflict with unrestricted, resumable delegation.
- Restricting delegates with tool allow lists: rejected by the owner; the delegate marker stops recursion without limiting work.

## Consequences

- Delegates can do anything the owner's account can, so review and merge gates (CI, branch policies) are the safety net.
- Delegate conversations accumulate in each CLI's history under `delegate:` / `review:` names; they are kept.
- `checks.x86_64-linux.agent-run` tests the launcher with stub CLIs: marker, no API keys, detached start, session saved before the end and on stop, per-CLI resume flags, separate conversations per job, bounded wait, fallback and reviewer choice.
- Each profile lists its agents in `autonix.agents` (default: none; the corporate profile lists Copilot only); `agent-run` uses only those, and `checks.x86_64-linux.agent-profiles` fails when a host installs an agent CLI its profile does not list. Delegates run on the profile's preferred model per agent (`autonix.agentModels`, with a stronger `deep` model for `--deep` jobs) or else the agent's own default; `agent-run` hard-codes none. On a Copilot-only host (whose Copilot plan may serve a single provider's models), `review` starts one fresh Copilot conversation.
