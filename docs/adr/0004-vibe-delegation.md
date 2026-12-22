# 0004. Vibe cross-agent delegation

Status: superseded by [0005](0005-agent-run.md)

## Context

Claude Code and Antigravity can delegate implementation slices and PR reviews to external agent CLIs. Vibe sessions need the same workflow without giving delegates the main session's git, PR, or deploy ownership. The mechanism crosses process and trust boundaries, and headless Vibe runs inherit the same user instructions as interactive sessions.

## Decision

- Generate `~/.vibe/AGENTS.md` from the shared `home/AGENTS.md` plus `home/vibe/AGENTS.md`. The Vibe section applies orchestration only to the interactive main session; a headless delegate performs only its assigned brief and never delegates again.
- Run implementation slices and PR reviews with the session's background-process interface, one process per delegate: `process.start` when the process namespace is available, or managed `bash` with `background: true`. Pass briefs through its environment as `DELEGATE_BRIEF` and select worktrees with `cwd`, avoiding foreground shell timeouts and shell interpolation. Every brief starts with an explicit headless-delegate no-recursion preamble; reviews use read-only task mode so that preamble is present. Collect output through `process.output` or `bash_output`.
- Reuse the marketplace Mistral and agy wrappers. Link the pinned Codex plugin from the existing flake input at `~/.vibe/delegates/codex` so its relative imports and companion runtime stay intact.
- Keep planning, integration, checks, git, PRs, and deploys in the main session. Use explicit `--fresh`/`--resume` and isolated worktrees for parallel writers.
- Do not change `default_agent`: headless `vibe -p` inherits it, so an orchestrator default would recurse into every delegate.

```mermaid
sequenceDiagram
    actor U as User
    participant M as Main Vibe session
    participant P as Background delegate
    participant R as Review processes

    U->>M: Task or PR
    M->>M: Plan and review directly
    M->>P: Background start with brief and cwd
    P-->>M: Output through an output cursor
    M->>M: Inspect diff and rerun checks
    M->>R: Start Codex, agy, and Mistral reviews
    R-->>M: Findings
    M->>M: Fix, re-review, commit, and open PR
```

## Alternatives

- Thin bash forwarding subagents keep delegate output out of the main context, but Vibe's 300-second foreground shell cap kills wrappers that budget 560 seconds or more. They also add shell quoting and allowlist complexity; Claude review identified this blocker.
- Dedicated review subcommands collect diffs automatically but do not accept a delegate preamble. Read-only task mode keeps the recursion guard explicit and reuses the same wrappers.
- Native-only Vibe subagents avoid external CLIs, but cannot provide an independent model family, collect the wrappers' review context, or choose isolated worktree placement.
- A custom `default_agent` orchestrator keeps mechanics out of shared instructions, but headless `vibe -p` inherits that default and would recurse into delegation.
- Porting the companion runtimes into this repository would make wrapper behavior locally owned, but duplicates thousands of lines of existing job, resume, diff, and output handling.

## Consequences

- Mistral review from a Vibe main session is a fresh-context pass, not an independent model-family review; Codex and agy supply that independence.
- Delegate output arrives in the main session through `process.output` or `bash_output`; readers can page it by cursor instead of adding a forwarding layer.
- Marketplace wrapper paths remain an external dependency for agy and Mistral. Missing paths follow the documented unavailable-reviewer fallback.
- The no-delegation guard travels in every brief and in the generated instructions; the existing Vibe wrapper's write restrictions remain instruction-level. The main session still verifies diff, commits, pushes, and checks.
- Whole-work-item auto-merge is not delegated; the main session retains PR and deploy ownership.
- `checks.x86_64-linux.vibe-delegation` validates generated instructions, the explicit delegate guard, read-only review guidance, deployed paths, the pinned companion, and the absence of a `default_agent` override.
