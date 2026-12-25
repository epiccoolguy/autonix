"""Behaviour test for the daily update: the real scripts and git, with a stub gh.

Usage: python3 scripts/create_pr_test.py   (needs git and jq)
"""

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
BASH = shutil.which("bash")

# A Check run's id is its commit. It fails when that commit's lock pins a revision starting with "bad".
GH_STUB = r"""#!BASH
set -euo pipefail
echo "$*" >>"$STUB/calls"
lock() { git show "$1:flake.lock"; }
api() {
  case "$1" in
  */statuses/*)
    sha="${1##*/}"; shift
    echo "$sha $*" >>"$STUB/statuses" ;;
  */jobs)
    sha="${1%/jobs}"; sha="${sha##*/}"
    step="Check flake and build all hosts" result=failure
    case "${BREAK:-}" in
    setup) step="Install Nix" ;;
    cancel) result=cancelled ;;
    esac
    if [ "${BREAK:-}" = runner ]; then echo '{"jobs":[{"id":1,"name":"Build","conclusion":"cancelled","steps":[]}]}'
    else echo '{"jobs":[{"id":1,"name":"Build","conclusion":"'$result'","steps":[{"name":"'$step'","conclusion":"'$result'"}]},{"id":2,"name":"Check flake","conclusion":"failure","steps":[{"name":"Require all builds","conclusion":"failure"}]}]}'; fi ;;
  */annotations) echo '[{"message":"The job was not acquired by Runner"}]' ;;
  *)
    sha="${1##*/}"
    if [ -n "${BREAK:-}" ] || lock "$sha" | grep -q '"rev": "bad'; then echo '{"status":"completed","conclusion":"failure","run_attempt":1}'
    else echo '{"status":"completed","conclusion":"success","run_attempt":1}'; fi ;;
  esac
}
filter=.
args=("$@")
for i in "${!args[@]}"; do [ "${args[$i]}" != --jq ] || filter="${args[$((i + 1))]}"; done
case "$1 $2" in
"api "*) api "${@:2}" | jq -r "$filter" ;;
"pr list") echo "${OPEN_PR:-}" ;;
"pr create" | "pr edit") while [ "$1" != --body ]; do shift; done; echo "$2" >"$STUB/body" ;;
"workflow run") git ls-remote origin "refs/heads/${*: -1}" | cut -f1 >>"$STUB/checked" ;;
"run list") while [ "$1" != --commit ]; do shift; done; echo "$2" ;;
"pr merge") while [ "$1" != --match-head-commit ]; do shift; done; git show "$2:flake.lock" >"$STUB/merged"; git show "$2:windows/lock.json" >"$STUB/merged-windows" ;;
*) echo "unexpected gh $*" >&2; exit 9 ;;
esac
"""


def lock(**revs: str) -> str:
    """A flake.lock whose root input nixpkgs is node nixpkgs_2, beside a transitive node named nixpkgs."""
    nodes = {
        "nixpkgs": {"locked": {"rev": "transitive"}},
        "nixpkgs_2": {"locked": {"rev": revs["nixpkgs"]}},
        "tool": {"inputs": {"nixpkgs": "nixpkgs"}, "locked": {"rev": revs["tool"]}},
        "root": {"inputs": {"nixpkgs": "nixpkgs_2", "tool": "tool"}},
    }
    return json.dumps({"nodes": nodes, "root": "root", "version": 7}, indent=2) + "\n"


class DailyUpdate(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.stub = self.root / "stub"
        self.stub.mkdir()
        gh = self.stub / "gh"
        gh.write_text(GH_STUB.replace("BASH", BASH, 1))
        gh.chmod(gh.stat().st_mode | stat.S_IXUSR)
        self.repo = self.root / "repo"
        self.git("init", "-q", "--bare", str(self.root / "origin.git"), cwd=self.root)
        self.git("init", "-q", "-b", "master", str(self.repo), cwd=self.root)
        shutil.copytree(SCRIPTS, self.repo / "scripts")
        await_check = self.repo / "scripts/await-check.sh"
        await_check.chmod(0o755)  # read-only when copied from the Nix store
        await_check.write_text(await_check.read_text().replace("/usr/bin/env bash", BASH, 1))
        self.lockfile = self.repo / "flake.lock"
        self.lockfile.write_text(lock(nixpkgs="old", tool="old"))
        self.windows_pins = self.repo / "windows/lock.json"
        self.windows_pins.parent.mkdir()
        self.windows_pins.write_text("old\n")
        self.git("add", "-A")
        self.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base")
        self.git("remote", "add", "origin", str(self.root / "origin.git"))
        self.git("push", "-q", "-u", "origin", "master")

    def git(self, *args: str, cwd: Path | None = None) -> str:
        return subprocess.run(
            ["git", *args], cwd=cwd or self.repo, check=True, text=True, capture_output=True
        ).stdout

    def update(self, new_lock: str, **env: str) -> int:
        self.lockfile.write_text(new_lock)
        self.windows_pins.write_text("new\n")
        result = subprocess.run(
            [sys.executable, "scripts/create_pr.py"],
            cwd=self.repo,
            text=True,
            capture_output=True,
            env={
                **os.environ,
                "PATH": f"{self.stub}:{os.environ['PATH']}",
                "HOME": str(self.root),
                "STUB": str(self.stub),
                "POLL": "0",
                "GITHUB_SERVER_URL": "https://github.example",
                "GITHUB_REPOSITORY": "o/r",
                **env,
            },
        )
        self.output = result.stdout + result.stderr
        return result.returncode

    def recorded(self, name: str) -> str:
        path = self.stub / name
        return path.read_text() if path.exists() else ""

    def states(self) -> list[str]:
        """The state each checked commit was given, in order."""
        by_sha = {}
        for line in self.recorded("statuses").splitlines():
            self.assertIn("context=Check flake", line)
            sha = line.split()[0]
            self.assertIn(f"target_url=https://github.example/o/r/actions/runs/{sha}", line)
            by_sha[sha] = line.split("state=")[1].split()[0]
        return [by_sha.get(sha, "none") for sha in self.recorded("checked").split()]

    def test_a_passing_update_merges(self) -> None:
        new = lock(nixpkgs="new", tool="new")
        self.assertEqual(self.update(new), 0, self.output)
        self.assertEqual(self.states(), ["success"])
        self.assertEqual(self.recorded("merged"), new)

    def test_a_broken_nixpkgs_is_held_back_and_the_rest_merges(self) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="bad", tool="new")), 0, self.output)
        self.assertEqual(self.states(), ["failure", "success"])
        self.assertEqual(self.recorded("merged"), lock(nixpkgs="old", tool="new"))
        self.assertEqual(self.recorded("merged-windows"), "new\n")
        failed = self.recorded("checked").split()[0]
        self.assertIn(f"actions/runs/{failed}", self.recorded("body"))
        self.assertIn("**tool**", self.recorded("body"))
        self.assertNotIn("**nixpkgs_2**", self.recorded("body"))
        self.assertIn("::error::", self.output)

    def test_another_broken_input_merges_nothing(self) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="new", tool="bad")), 0, self.output)
        self.assertEqual(self.states(), ["failure", "failure"])
        self.assertEqual(self.recorded("merged"), "")

    def test_a_broken_nixpkgs_alone_is_checked_once(self) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="bad", tool="old")), 0, self.output)
        self.assertEqual(self.states(), ["failure"])
        self.assertEqual(self.recorded("merged"), "")

    def test_an_unchanged_nixpkgs_is_not_retried(self) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="old", tool="bad")), 0, self.output)
        self.assertEqual(self.states(), ["failure"])

    def assert_nixpkgs_is_not_blamed(self, **env: str) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="new", tool="new"), **env), 0, self.output)
        self.assertEqual(self.states(), ["failure"])
        self.assertEqual(self.recorded("merged"), "")

    def test_a_missing_runner_does_not_hold_nixpkgs_back(self) -> None:
        self.assert_nixpkgs_is_not_blamed(BREAK="runner", RERUN_UNTIL="0")
        self.assertNotIn("run rerun", self.recorded("calls"))

    def test_a_cancelled_check_does_not_hold_nixpkgs_back(self) -> None:
        self.assert_nixpkgs_is_not_blamed(BREAK="cancel")

    def test_a_failed_setup_step_does_not_hold_nixpkgs_back(self) -> None:
        self.assert_nixpkgs_is_not_blamed(BREAK="setup")

    def test_the_next_update_replaces_a_failed_one(self) -> None:
        self.update(lock(nixpkgs="bad", tool="bad"))
        self.git("checkout", "-q", "master")
        for name in ("statuses", "checked"):
            (self.stub / name).unlink()
        new = lock(nixpkgs="newer", tool="newer")
        self.assertEqual(self.update(new, OPEN_PR="7"), 0, self.output)
        self.assertEqual(self.states(), ["success"])
        self.assertEqual(self.recorded("merged"), new)


if __name__ == "__main__":
    unittest.main()
