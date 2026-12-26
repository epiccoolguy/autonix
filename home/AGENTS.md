# Global Agent Instructions

macOS, or NixOS-WSL on Miguels-Desktop; on macOS the GNU/Linux userland precedes Apple's BSD tools in `PATH` - assume GNU flags either way. Commands run in bash 5 (Claude), zsh with bash-like globbing (Codex, Antigravity), or `/bin/bash` 3.2 (Copilot) - write bash that also runs on 3.2. Scripts use `#!/usr/bin/env bash`, never `/bin/bash` (3.2). On macOS `docker` is podman; its machine is off by default and starts on first use - `podman machine stop` when done. On NixOS `docker` is native. Remove throwaway containers with their volumes: `docker rm -fv`, even if started with `--rm`, and `docker compose down -v` only if its named volumes are throwaway too.

## Always

- Concise, direct responses; follow intentional repo conventions. Do not copy accidental complexity or expand the task into an architecture rewrite.
- No code comments unless the WHY is non-obvious; no error handling for impossible scenarios.
- Before coding, inspect the existing implementation and choose the simplest direct, local, idiomatic solution to the actual requirements. Keep dependencies and effects visible; introduce structure only for a concrete benefit.
- Prefer deep modules that hide meaningful complexity behind a small public interface; test behavior through that interface. Decide externally consumed interface and breaking changes yourself; record them where the repo records decisions.
- Use ASCII by default; Unicode is fine in string literals and constants when it is intended content.
- For code/config changes, review and simplify the diff: question each added construct and remove unneeded structure and speculative behavior while preserving correctness and real boundaries. Run applicable static checks then tests, fix findings caused by the change, and rerun affected checks. Report failures and skipped checks plainly.
- Secrets: read tokens from the environment or `~/.env`; never print them or write them anywhere else.
- Never change cluster state directly - GitOps only.
- Ship to production, then fix forward: a reversible change merges and deploys as soon as checks are green and reviews raise no P0/P1; watch it live and fix forward or roll back at once. No soak periods, dry-run weeks or "wait for a window" unless I ask; keep only the gates that protect irreversible changes (backup and rollback path). Never wait for my approval, label or go-ahead: hand me only steps that physically need my sudo, passkey or biometrics, batched.
- Plans for my review: concise but unambiguous. Use numbered concrete steps, followed by unresolved questions, if any.

## Read before the matching work

- Designing, implementing, refactoring, or reviewing code: `~/.agents/skills/simple-code/SKILL.md`
- Architecture - decisions expensive to reverse or crossing a process, data, trust, or ownership boundary (services, capabilities, messaging, data ownership, audit, actors, frontends and login/tokens, public APIs, sites, decision records): `~/.agents/skills/simple-architecture/SKILL.md`
- Writing, changing, or reviewing tests, CI test gates, or deploy checks, fixing a bug, and verifying a code change before declaring it done: `~/.agents/skills/simple-testing/SKILL.md`
- Commits, branches, worktrees, PRs, merges: `~/.config/agents/git.md`
- A step that needs my sudo, passkey or biometrics: `~/.config/agents/owner-steps.md`
- Running alongside other sessions, or depending on another session's work: `~/.config/agents/parallel-sessions.md`
- Toolchains, devShells, flakes, running project tools, configuring a versioned tool, formatting Nix: `~/.config/agents/dev-environments.md`
- Kubernetes, ArgoCD, deploys, promotions, release tags: `~/.config/agents/deploys.md`
- Editing agent instruction files (this one included), skills, or agent memory: `~/.config/agents/instruction-files.md`
