#!/usr/bin/env python3

from __future__ import annotations

import argparse
import itertools
import json
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

BUILD_FAILED = 3  # scripts/await-check.sh
WINDOWS = "windows"  # the folder of pins windows/update-lock.sh bumps, one more source beside the flake inputs

Lock = dict[str, Any]


# Leaves time to merge what passed before GitHub ends the job at 6 hours.
GIVE_UP = time.time() + float(os.environ.get("GIVE_UP_AFTER", 5.5 * 3600))


class Undecided(Exception):
    """The check gave no answer about the sources."""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Commit flake.lock to a bot branch, create or update a pull request, and merge it once its check passes, without the sources that break it."
    )
    parser.add_argument(
        "--branch",
        default=os.environ.get("BRANCH", "bot/daily-nix-flake-update"),
        help="Bot branch name (default: $BRANCH env var or bot/daily-nix-flake-update).",
    )
    parser.add_argument(
        "--base-branch",
        default=os.environ.get("BASE_BRANCH", "master"),
        help="Target base branch (default: $BASE_BRANCH env var or master).",
    )
    parser.add_argument(
        "--lockfile",
        default="flake.lock",
        help="Path to the updated flake.lock (default: flake.lock).",
    )
    parser.add_argument(
        "--commit-message",
        default="chore: daily nix flake update",
        help="Commit message.",
    )
    parser.add_argument(
        "--pr-title",
        default="chore: daily nix flake update",
        help="Pull request title.",
    )
    return parser.parse_args()


def run(cmd: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, check=True, text=True, **kwargs)


def run_output(cmd: list[str]) -> str:
    return subprocess.run(cmd, check=True, text=True, capture_output=True).stdout.strip()


def short(rev: str) -> str:
    return rev[:7] if rev else rev


def pinned(lock: Lock, node: str) -> Any:
    """A locked input with its own inputs in place of their node names, which Nix renumbers freely."""
    inputs = lock["nodes"][node].get("inputs", {})
    return lock["nodes"][node] | {
        "inputs": {name: pinned(lock, ref) if isinstance(ref, str) else ref for name, ref in inputs.items()}
    }


def changed_sources(old: Lock, new: Lock) -> list[str]:
    """The inputs in both locks that differ. Ones flake.nix gained or lost can't be held back."""
    before, after = pinned(old, "root")["inputs"], pinned(new, "root")["inputs"]
    return [name for name in after if name in before and after[name] != before[name]]


def combine(old: Lock, new: Lock, updated: frozenset[str]) -> Lock:
    """The new lock with every source that is not in updated, and that source's own inputs, as in old."""
    nodes: dict[str, Any] = {}

    def copy(lock: Lock, node: str | list[str]) -> str | list[str]:
        if isinstance(node, list):
            return node  # follows another input
        name, n = node, 2
        while name in nodes:
            name, n = f"{node}_{n}", n + 1
        nodes[name] = dict(lock["nodes"][node])
        if inputs := nodes[name].get("inputs"):
            nodes[name]["inputs"] = {k: copy(lock, ref) for k, ref in inputs.items()}
        return name

    sources = new["nodes"]["root"]["inputs"]
    held = {name for name in changed_sources(old, new) if name not in updated}
    root = {
        name: copy(old, old["nodes"]["root"]["inputs"][name]) if name in held else copy(new, ref)
        for name, ref in sources.items()
    }
    nodes["root"] = {"inputs": root}
    return new | {"nodes": nodes}


class Update:
    """Finds the sources that pass Check together, by checking ever smaller groups on the bot branch."""

    def __init__(self, branch: str, lockfile: Path, base: str, full: str, sources: list[str]) -> None:
        self.branch, self.lockfile, self.base, self.full = branch, lockfile, base, full
        self.old: Lock = json.loads(run_output(["git", "show", f"{base}:{lockfile}"]))
        self.new: Lock = json.loads(lockfile.read_text())
        self.sources = frozenset(sources)
        self.accepted: frozenset[str] = frozenset()
        self.accepted_commit = ""
        self.failed: dict[frozenset[str], str] = {}  # group -> the failed run's URL
        self.held: dict[str, str] = {}  # source -> why

    def passes(self, candidates: list[str]) -> bool:
        """Whether the candidates pass along with what is already accepted, which they then join."""
        group = self.accepted | set(candidates)
        if group in self.failed:
            return False
        if self.failed and time.time() >= float(os.environ["RERUN_UNTIL"]):
            raise Undecided("no time left")
        self.commit(group)
        code, url, commit = check(self.branch)
        if code == BUILD_FAILED:
            self.failed[group] = url
            return False
        if code:
            raise Undecided(f"[no result]({url})")
        self.accepted, self.accepted_commit = group, commit
        for name in candidates:
            self.held.pop(name, None)
        return True

    def search(self, candidates: list[str]) -> None:
        if self.passes(candidates):
            return
        if len(candidates) < 2:
            url = self.failed[self.accepted | set(candidates)]
            self.held |= {name: f"[fails together with the other updates]({url})" for name in candidates}
            return
        # Most packages come from nixpkgs, so it is the likeliest to break: try the rest without it.
        first = [c for c in candidates if c != "nixpkgs"]
        if len(first) == len(candidates):
            first = candidates[: len(candidates) // 2]
        self.search(first)
        self.search([c for c in candidates if c not in first])

    def retry_held(self) -> None:
        """A held source may only need one that was accepted later, or that is held as well."""
        held = list(self.held)
        groups = (list(g) for size in range(2, len(held)) for g in itertools.combinations(held, size))
        if any([self.passes([name]) for name in held]) or any(self.passes(group) for group in groups):
            self.retry_held()

    def commit(self, group: frozenset[str]) -> None:
        if group == self.sources:
            return  # already pushed
        self.lockfile.write_text(json.dumps(combine(self.old, self.new, group), indent=2, sort_keys=True) + "\n")
        windows = self.full if WINDOWS in group else self.base
        run(["git", "restore", f"--source={windows}", "--staged", "--worktree", WINDOWS])
        run(["git", "commit", "--amend", "--no-edit", str(self.lockfile), WINDOWS])
        try:
            run(["git", "push", "--force-with-lease", "origin", self.branch])
        except subprocess.CalledProcessError:
            raise Undecided("the update could not be pushed")


def check(branch: str) -> tuple[int, str, str]:
    """Check the pushed HEAD and report on it: await-check's exit code, the run's URL and the commit."""
    sha = run_output(["git", "rev-parse", "HEAD"])
    try:
        # GITHUB_TOKEN pushes don't trigger pull_request workflows, but a dispatch does.
        run(["gh", "workflow", "run", "check.yml", "--ref", branch])
    except subprocess.CalledProcessError:
        raise Undecided("the check could not be started")
    run_id = ""
    for _ in range(30):
        time.sleep(float(os.environ.get("POLL", "10")))
        run_id = subprocess.run([
            "gh", "run", "list",
            "--workflow", "check.yml",
            "--event", "workflow_dispatch",
            "--commit", sha,
            "--json", "databaseId",
            "--jq", ".[0].databaseId // empty",
        ], text=True, stdout=subprocess.PIPE).stdout.strip()
        if run_id:
            break
    if not run_id:
        raise Undecided("the dispatched check run was not found")
    try:
        code = subprocess.run(["scripts/await-check.sh", run_id], timeout=GIVE_UP - time.time()).returncode
    except subprocess.TimeoutExpired:
        subprocess.run(["gh", "run", "cancel", run_id])
        raise Undecided("its check took too long")
    url = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{run_id}"
    # Branch rules ignore check runs from dispatched workflows; report the run as the
    # commit status they do count.
    status = subprocess.run([
        "gh", "api", f"repos/{{owner}}/{{repo}}/statuses/{sha}",
        "-f", f"state={'failure' if code else 'success'}",
        "-f", "context=Check flake",
        "-f", f"target_url={url}",
    ])
    if status.returncode:
        raise Undecided("its result could not be reported")
    return code, url, sha


def merge(branch: str, commit: str) -> None:
    for attempt in range(10):
        # GitHub needs a moment to see a branch that was just moved back.
        time.sleep(float(os.environ.get("POLL", "10")) if attempt else 0)
        cmd = ["gh", "pr", "merge", branch, "--rebase", "--delete-branch", "--match-head-commit", commit]
        if subprocess.run(cmd).returncode == 0:
            return
    raise SystemExit(f"error: {commit} passed its check but could not be merged")


def build_body(old: Lock, new: Lock) -> str:
    def rev(lock: Lock, name: str) -> str:
        return short(lock["nodes"][lock["nodes"]["root"]["inputs"][name]]["locked"].get("rev", "?"))

    lines = [f"- **{name}**: `{rev(old, name)}` → `{rev(new, name)}`" for name in changed_sources(old, new)]
    prefix = "Automated daily nix flake update."
    return "\n\n".join([prefix, "## Changes", "\n".join(lines)]) if lines else prefix


def main() -> int:
    args = parse_args()
    branch: str = args.branch
    base_branch: str = args.base_branch
    lockfile = Path(args.lockfile)

    if branch == base_branch:
        print(
            f"Refusing to push: automation branch equals default branch ({base_branch}).",
            file=sys.stderr,
        )
        return 1

    if not branch.startswith("bot/"):
        print(
            "Refusing to push: automation branch must start with bot/.",
            file=sys.stderr,
        )
        return 1

    if not lockfile.exists():
        print(f"error: {lockfile} does not exist", file=sys.stderr)
        return 1

    base = run_output(["git", "rev-parse", "HEAD"])
    old: Lock = json.loads(run_output(["git", "show", f"{base}:{lockfile}"]))
    new: Lock = json.loads(lockfile.read_text())
    sources = changed_sources(old, new)
    if run_output(["git", "status", "--porcelain", WINDOWS]):
        sources.append(WINDOWS)
    if not sources and old["nodes"]["root"]["inputs"].keys() == new["nodes"]["root"]["inputs"].keys():
        print("No source changed.")
        return 0
    body = build_body(old, new)

    try:
        run(["git", "config", "user.name", "github-actions[bot]"])
        run(["git", "config", "user.email", "github-actions[bot]@users.noreply.github.com"])
        run(["git", "checkout", "-B", branch])
        run(["git", "add", str(lockfile), "windows"])
        run(["git", "commit", "-m", args.commit_message])
        run(["git", "push", "--force-with-lease", "--set-upstream", "origin", branch])
    except subprocess.CalledProcessError as e:
        print(f"error: git operation failed with exit code {e.returncode}", file=sys.stderr)
        return e.returncode

    try:
        existing_pr = run_output([
            "gh", "pr", "list",
            "--head", branch,
            "--base", base_branch,
            "--state", "open",
            "--json", "number",
            "--jq", ".[0].number",
        ])

        if existing_pr:
            print(f"Updating pull request #{existing_pr}")
            run(["gh", "pr", "edit", existing_pr, "--body", body])
        else:
            run([
                "gh", "pr", "create",
                "--head", branch,
                "--base", base_branch,
                "--title", args.pr_title,
                "--body", body,
            ])

        # Shared by all checks, so that the search fits the job's 6 hours.
        os.environ.setdefault("RERUN_UNTIL", str(int(time.time()) + 4 * 3600))
        update = Update(branch, lockfile, base, run_output(["git", "rev-parse", "HEAD"]), sources)
        try:
            update.search(sources)
            update.retry_held()
        except Undecided as e:
            update.held |= {s: f"not checked: {e}" for s in sources if s not in update.accepted | update.held.keys()}

        # The last group checked may have failed: go back to the one that passed, else to the whole update.
        run(["git", "reset", "--hard", update.accepted_commit or update.full])
        run(["git", "push", "--force-with-lease", "origin", branch])
        if update.held:
            merged_body = build_body(old, json.loads(lockfile.read_text()))
            held = "\n".join(f"- **{name}**: {why}" for name, why in update.held.items())
            run(["gh", "pr", "edit", branch, "--body", f"{merged_body}\n\n## Held back\n\n{held}"])
        if not update.accepted_commit:
            print(f"::error::Nothing merged. Held back: {', '.join(update.held)}", file=sys.stderr)
            return 1
        merge(branch, update.accepted_commit)
    except subprocess.CalledProcessError as e:
        print(f"error: gh operation failed with exit code {e.returncode}", file=sys.stderr)
        return e.returncode

    if update.held:
        # Merged, but red until they move again: they also carry security updates.
        print(f"::error::Merged, but held back: {', '.join(update.held)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
