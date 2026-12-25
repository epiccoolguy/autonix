#!/usr/bin/env bash
# Waits for a Check run and exits 0 once it passes. Reruns its failed jobs when all that went wrong is
# that GitHub had no runner for one: hosted macOS capacity runs out for hours at a time, and GitHub
# gives up on a job after 15 minutes. Any other failure exits at once: 3 when
# the build itself failed (check.yml's "Check flake and build all hosts" step), else 1.
# Usage: scripts/await-check.sh <run id>   (GH_TOKEN with actions: write; GH_REPO, or run in a checkout)
set -euo pipefail

run="repos/{owner}/{repo}/actions/runs/$1"
rerun_until="${RERUN_UNTIL:-$(($(date +%s) + 4 * 3600))}"

# The failed jobs that did run (steps), other than the summary job, whose result only follows theirs.
failed() { gh api "$run/jobs" --jq '.jobs[] | select(.conclusion != "success" and .name != "Check flake" and (.steps | length) > 0) | .name'; }
build_failed() { [ -n "$(gh api "$run/jobs" --jq '.jobs[].steps[]? | select(.name == "Check flake and build all hosts" and .conclusion == "failure") | .name')" ]; }
no_runner() {
  local id found=""
  for id in $(gh api "$run/jobs" --jq '.jobs[] | select(.conclusion != "success" and (.steps | length) == 0) | .id'); do
    gh api "repos/{owner}/{repo}/check-runs/$id/annotations" --jq '.[].message' | grep -q 'not acquired by Runner' || return 1
    found=1
  done
  [ -n "$found" ]
}

while :; do
  # One failed read in hours of waiting is not the check's failure.
  if ! state="$(gh api "$run" --jq '"\(.status) \(.conclusion) \(.run_attempt)"')" || [[ "$state" != completed* ]]; then
    # No use waiting for the other system's runner once one build has failed.
    if build_failed; then
      echo "a build failed" >&2
      gh run cancel "$1" || true
      exit 3
    fi
    sleep "${POLL:-30}"
    continue
  fi
  read -r _ conclusion attempt <<<"$state"
  [ "$conclusion" != success ] || { echo "passed on attempt $attempt"; exit 0; }
  broken="$(failed)"
  if [ -n "$broken" ] || ! no_runner; then
    echo "not a missing runner ($conclusion): ${broken:-no failed job}" >&2
    ! build_failed || exit 3
    exit 1
  fi
  [ "$(date +%s)" -lt "$rerun_until" ] || { echo "::error::GitHub had no runner in $attempt attempts" >&2; exit 1; }
  echo "::warning::GitHub had no runner on attempt $attempt: rerunning"
  gh run rerun "$1" --failed
  # The run reads as completed until the new attempt is registered.
  until [ "$(gh api "$run" --jq .run_attempt)" -gt "$attempt" ]; do sleep "${POLL:-5}"; done
done
