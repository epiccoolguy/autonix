# 0007. Prefer native tools for same-agent delegation

Status: accepted. Amends the same-agent routing policy in [0005](0005-agent-run.md).

## Context

On the Copilot-only corporate host, `agent-run review` launches another Copilot CLI conversation. This gives the reviewer fresh context but not another agent family. The same trade-off applies when an agent delegates to itself on any host.

## Decision

Use the current agent's native subagent or review tool for same-agent work when it fits. Use `agent-run` for cross-agent work, including PR reviews when other families are available, and for detached or resumable CLI conversations. If no cross-agent reviewer returns a review, prefer a native reviewer to a same-agent CLI job; `agent-run review` therefore never falls back from another agent to the caller's own.

```mermaid
flowchart LR
    A[Main agent] -->|Same agent when supported| B[Native subagent or reviewer]
    A -->|Cross-agent or separate CLI job needed| C[agent-run]
    C --> D[Delegate CLI]
```

## Alternatives

- Route everything through `agent-run`: consistent job IDs, but a separate process and conversation even when the host can delegate natively.
- Use only native tools: simpler in a single client, but loses reviews from other families and resumable CLI jobs.

## Consequences

All hosts share the same routing policy. Native delegates can return findings directly to their parent when the client supports it. When every other agent is unavailable, `agent-run review` reports the skips and fails, so the caller runs one native review instead of up to three CLI self-reviews. On a host with no other agent it still starts one fresh conversation of the caller's own.
