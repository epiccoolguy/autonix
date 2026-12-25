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

# A Check run's id is its commit. Its Linux build fails when the commit pins something starting with
# "bad", or a revision "x-needs-y" without a revision "y...". The run itself then never completes, like
# one still waiting for a macOS runner. From the HANG-th check on, no build ends either.
GH_STUB = r"""#!BASH
set -euo pipefail
echo "$*" >>"$STUB/calls"
broken() {
  pins="$(git show "$1:flake.lock" "$1:windows/lock.json")"
  ! grep -q '"bad' <<<"$pins" || return 0
  for needed in $(grep -oP '"\w+-needs-\K\w+' <<<"$pins"); do
    grep -q "\"rev\": \"$needed" <<<"$pins" || return 0
  done
  return 1
}
hangs() { [ -n "${HANG:-}" ] && [ "$(grep -n "$1" "$STUB/checked" | cut -d: -f1 | head -1)" -ge "$HANG" ]; }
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
    if hangs "$sha"; then echo '{"jobs":[]}'
    elif [ "${BREAK:-}" = runner ]; then echo '{"jobs":[{"id":1,"name":"Build","conclusion":"cancelled","steps":[]}]}'
    else echo '{"jobs":[{"id":1,"name":"Build","conclusion":"'$result'","steps":[{"name":"'$step'","conclusion":"'$result'"}]},{"id":2,"name":"Check flake","conclusion":"failure","steps":[{"name":"Require all builds","conclusion":"failure"}]}]}'; fi ;;
  */annotations) echo '[{"message":"The job was not acquired by Runner"}]' ;;
  *)
    sha="${1##*/}"
    if [ -n "${BREAK:-}" ]; then echo '{"status":"completed","conclusion":"failure","run_attempt":1}'
    elif hangs "$sha" || broken "$sha"; then echo '{"status":"in_progress","conclusion":null,"run_attempt":1}'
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
"workflow run")
  [ "$(cat "$STUB/checked" 2>/dev/null | wc -l)" -lt "$((${FAIL_DISPATCH:-99} - 1))" ] || { echo "HTTP 502" >&2; exit 1; }
  git ls-remote origin "refs/heads/${*: -1}" | cut -f1 >>"$STUB/checked" ;;
"run cancel") ;;
"run list") while [ "$1" != --commit ]; do shift; done; echo "$2" ;;
"pr merge") while [ "$1" != --match-head-commit ]; do shift; done
  [ "$(git ls-remote origin refs/heads/bot/daily-nix-flake-update | cut -f1)" = "$2" ]
  echo "$2" >"$STUB/merged" ;;
*) echo "unexpected gh $*" >&2; exit 9 ;;
esac
"""


INPUTS = ("cask", "darwin", "nixpkgs", "tool")


def lock(renumbered: bool = False, **revs: str) -> str:
    """A flake.lock with INPUTS at "old" unless given. darwin follows the root nixpkgs; tool has its own.

    Renumbered, the two nixpkgs nodes swap names, as Nix does when inputs come and go.
    """
    root, own = ("nixpkgs", "nixpkgs_2") if renumbered else ("nixpkgs_2", "nixpkgs")
    rev = {name: revs.get(name, "old") for name in INPUTS}
    nodes = {
        "cask": {"locked": {"rev": rev["cask"]}},
        "darwin": {"inputs": {"nixpkgs": ["nixpkgs"]}, "locked": {"rev": rev["darwin"]}},
        root: {"locked": {"rev": rev["nixpkgs"]}},
        own: {"locked": {"rev": f"tools-{rev['tool']}"}},
        "tool": {"inputs": {"nixpkgs": own}, "locked": {"rev": rev["tool"]}},
        "root": {"inputs": {"cask": "cask", "darwin": "darwin", "nixpkgs": root, "tool": "tool"}},
    }
    return json.dumps({"nodes": nodes, "root": "root", "version": 7}, indent=2, sort_keys=True) + "\n"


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
        self.lockfile.write_text(lock())
        self.windows_pins = self.repo / "windows/lock.json"
        self.windows_pins.parent.mkdir()
        self.windows_pins.write_text('"old"\n')
        self.git("add", "-A")
        self.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base")
        self.git("remote", "add", "origin", str(self.root / "origin.git"))
        self.git("push", "-q", "-u", "origin", "master")

    def git(self, *args: str, cwd: Path | None = None) -> str:
        return subprocess.run(
            ["git", *args], cwd=cwd or self.repo, check=True, text=True, capture_output=True
        ).stdout

    def update(self, new_lock: str, windows: str = "old", **env: str) -> int:
        self.lockfile.write_text(new_lock)
        self.windows_pins.write_text(f'"{windows}"\n')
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
        self.state_by_sha = by_sha
        return [by_sha.get(sha, "none") for sha in self.recorded("checked").split()]

    def merged(self) -> dict[str, str]:
        """The revision of each source in the merged commit, which must itself have passed."""
        sha = self.recorded("merged").strip()
        if not sha:
            return {}
        self.states()
        self.assertEqual(self.state_by_sha[sha], "success")
        nodes = json.loads(self.git("show", f"{sha}:flake.lock"))["nodes"]
        inputs = nodes["root"]["inputs"]
        revs = {name: nodes[inputs[name]]["locked"]["rev"] for name in INPUTS}
        own = nodes[nodes[inputs["tool"]]["inputs"]["nixpkgs"]]["locked"]["rev"]
        self.assertEqual(own, f"tools-{revs['tool']}")
        return revs | {"windows": json.loads(self.git("show", f"{sha}:windows/lock.json"))}

    def assert_held_back(self, *names: str) -> None:
        held = self.recorded("body").split("## Held back")[1]
        self.assertEqual(sorted(line.split("**")[1] for line in held.splitlines() if "**" in line), sorted(names))
        self.assertIn("::error::", self.output)

    def test_a_passing_update_merges(self) -> None:
        new = lock(cask="new", darwin="new", nixpkgs="new", tool="new")
        self.assertEqual(self.update(new, windows="new"), 0, self.output)
        self.assertEqual(self.states(), ["success"])
        self.assertEqual(
            self.merged(), {"cask": "new", "darwin": "new", "nixpkgs": "new", "tool": "new", "windows": "new"}
        )
        self.assertEqual(self.git("show", f"{self.recorded('merged').strip()}:flake.lock"), new)
        self.assertNotIn("Held back", self.recorded("body"))

    def test_a_broken_nixpkgs_is_held_back_after_one_more_check(self) -> None:
        new = lock(cask="new", darwin="new", nixpkgs="bad", tool="new")
        self.assertNotEqual(self.update(new, windows="new"), 0, self.output)
        self.assertEqual(self.states(), ["failure", "success"])
        self.assertEqual(
            self.merged(), {"cask": "new", "darwin": "new", "nixpkgs": "old", "tool": "new", "windows": "new"}
        )
        self.assert_held_back("nixpkgs")
        self.assertIn(f"actions/runs/{self.recorded('checked').split()[0]}", self.recorded("body"))

    def test_only_the_broken_source_is_held_back(self) -> None:
        for broken in ("cask", "darwin", "tool"):
            with self.subTest(broken):
                self.doCleanups()
                self.setUp()
                revs = {name: "new" for name in INPUTS} | {broken: "bad"}
                self.assertNotEqual(self.update(lock(**revs), windows="new"), 0, self.output)
                self.assertEqual(self.merged(), revs | {broken: "old", "windows": "new"})
                self.assert_held_back(broken)

    def test_several_broken_sources_are_held_back(self) -> None:
        new = lock(cask="bad", darwin="new", nixpkgs="bad", tool="new")
        self.assertNotEqual(self.update(new, windows="new"), 0, self.output)
        self.assertEqual(
            self.merged(), {"cask": "old", "darwin": "new", "nixpkgs": "old", "tool": "new", "windows": "new"}
        )
        self.assert_held_back("cask", "nixpkgs")

    def test_a_source_that_needs_another_ones_update_merges_with_it(self) -> None:
        for nixpkgs in ("pkgs", "pkgs-needs-darwin"):
            with self.subTest(nixpkgs):
                self.doCleanups()
                self.setUp()
                new = lock(cask="new", darwin="darwin-needs-pkgs", nixpkgs=nixpkgs, tool="bad")
                self.assertNotEqual(self.update(new, windows="new"), 0, self.output)
                self.assertEqual(
                    self.merged(),
                    {"cask": "new", "darwin": "darwin-needs-pkgs", "nixpkgs": nixpkgs, "tool": "old", "windows": "new"},
                )
                self.assert_held_back("tool")

    def test_what_passed_merges_when_a_later_check_gives_no_answer(self) -> None:
        for env in ({"FAIL_DISPATCH": "3"}, {"HANG": "3", "GIVE_UP_AFTER": "6"}):
            with self.subTest(env):
                self.doCleanups()
                self.setUp()
                new = lock(cask="new", darwin="new", tool="bad")
                self.assertNotEqual(self.update(new, **env), 0, self.output)
                self.assertEqual(self.merged()["cask"], "new")
                self.assertEqual(self.merged()["tool"], "old")
                self.assertIn("not checked", self.recorded("body"))

    def test_what_passed_merges_when_a_later_push_fails(self) -> None:
        hook = self.repo / ".git/hooks/pre-push"
        hook.parent.mkdir(exist_ok=True)
        # The pushes are: the whole update, cask (passes), darwin with it (fails).
        hook.write_text(f'#!{BASH}\necho >>"$STUB/pushes"; [ "$(wc -l <"$STUB/pushes")" != 3 ]\n')
        hook.chmod(0o755)
        self.assertNotEqual(self.update(lock(cask="new", darwin="new", tool="bad")), 0, self.output)
        self.assertEqual(self.merged()["cask"], "new")

    def test_two_held_sources_that_need_each_other_merge_despite_two_broken_ones(self) -> None:
        new = lock(cask="bad", darwin="darwin-needs-pkgs", nixpkgs="pkgs-needs-darwin", tool="bad")
        self.assertNotEqual(self.update(new), 0, self.output)
        self.assertEqual(self.merged()["nixpkgs"], "pkgs-needs-darwin")
        self.assert_held_back("cask", "tool")

    def test_inputs_added_to_or_removed_from_the_flake_go_along(self) -> None:
        for nixpkgs, added in (("new", True), ("old", True), ("bad", True), ("old", False)):
            with self.subTest(nixpkgs=nixpkgs, added=added):
                self.doCleanups()
                self.setUp()
                new = json.loads(lock(cask="new" if nixpkgs == "bad" else "old", nixpkgs=nixpkgs))
                if added:
                    new["nodes"]["extra"] = {"locked": {"rev": "new"}}
                    new["nodes"]["root"]["inputs"]["extra"] = "extra"
                else:
                    del new["nodes"]["root"]["inputs"]["cask"], new["nodes"]["cask"]
                self.assertEqual(self.update(json.dumps(new)) != 0, nixpkgs == "bad", self.output)
                sha = self.recorded("merged").strip()
                inputs = json.loads(self.git("show", f"{sha}:flake.lock"))["nodes"]["root"]["inputs"]
                self.assertEqual(("extra" in inputs, "cask" in inputs), (added, added))

    def test_the_changes_list_only_what_changed(self) -> None:
        self.update(lock(renumbered=True, cask="new", nixpkgs="bad"))
        changes = self.recorded("body").split("## Held back")[0]
        self.assertEqual([line for line in changes.splitlines() if "**" in line], ["- **cask**: `old` → `new`"])

    def test_broken_windows_pins_are_held_back(self) -> None:
        self.assertNotEqual(self.update(lock(cask="new"), windows="bad"), 0, self.output)
        self.assertEqual(
            self.merged(), {"cask": "new", "darwin": "old", "nixpkgs": "old", "tool": "old", "windows": "old"}
        )
        self.assert_held_back("windows")

    def test_a_held_back_source_keeps_its_own_inputs_when_nodes_are_renumbered(self) -> None:
        new = lock(renumbered=True, cask="new", nixpkgs="new", tool="bad")
        self.assertNotEqual(self.update(new), 0, self.output)
        self.assertEqual(
            self.merged(), {"cask": "new", "darwin": "old", "nixpkgs": "new", "tool": "old", "windows": "old"}
        )

    def test_nothing_merges_when_every_source_is_broken(self) -> None:
        self.assertNotEqual(self.update(lock(cask="bad", tool="bad")), 0, self.output)
        self.assertEqual(self.merged(), {})
        head = self.git("ls-remote", "origin", "refs/heads/bot/daily-nix-flake-update").split()[0]
        self.assertEqual(self.state_by_sha_of(head), "failure")
        self.assertEqual(json.loads(self.git("show", f"{head}:flake.lock"))["nodes"]["tool"]["locked"]["rev"], "bad")

    def state_by_sha_of(self, sha: str) -> str:
        self.states()
        return self.state_by_sha[sha]

    def test_a_single_broken_source_is_checked_once(self) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="bad")), 0, self.output)
        self.assertEqual(self.states(), ["failure"])
        self.assertEqual(self.merged(), {})

    def test_the_search_stops_when_time_is_up(self) -> None:
        self.assertNotEqual(self.update(lock(cask="new", tool="bad"), RERUN_UNTIL="0"), 0, self.output)
        self.assertEqual(self.states(), ["failure"])
        self.assertEqual(self.merged(), {})

    def test_a_failed_build_does_not_wait_for_the_other_system(self) -> None:
        self.update(lock(nixpkgs="bad"))
        self.assertIn(f"run cancel {self.recorded('checked').split()[0]}", self.recorded("calls"))

    def test_renumbered_nodes_alone_are_no_update(self) -> None:
        self.assertEqual(self.update(lock(renumbered=True)), 0, self.output)
        self.assertEqual(self.recorded("calls"), "")

    def assert_no_source_is_blamed(self, **env: str) -> None:
        self.assertNotEqual(self.update(lock(nixpkgs="new", tool="new"), **env), 0, self.output)
        self.assertEqual(self.states(), ["failure"])
        self.assertEqual(self.merged(), {})

    def test_a_missing_runner_is_no_broken_source(self) -> None:
        self.assert_no_source_is_blamed(BREAK="runner", RERUN_UNTIL="0")
        self.assertNotIn("run rerun", self.recorded("calls"))

    def test_a_cancelled_check_is_no_broken_source(self) -> None:
        self.assert_no_source_is_blamed(BREAK="cancel")

    def test_a_failed_setup_step_is_no_broken_source(self) -> None:
        self.assert_no_source_is_blamed(BREAK="setup")

    def test_the_next_update_replaces_a_failed_one(self) -> None:
        self.update(lock(nixpkgs="bad", tool="bad"))
        self.git("checkout", "-q", "master")
        for name in ("statuses", "checked"):
            (self.stub / name).unlink()
        self.assertEqual(self.update(lock(nixpkgs="newer", tool="newer"), OPEN_PR="7"), 0, self.output)
        self.assertEqual(self.states(), ["success"])
        self.assertEqual(self.merged()["nixpkgs"], "newer")


if __name__ == "__main__":
    unittest.main()
