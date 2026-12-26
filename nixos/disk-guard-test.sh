#!/usr/bin/env bash
# Runs disk-guard.sh against fake commands: disk-guard-test.sh <disk-guard.sh>
set -euo pipefail
guard=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export RUNTIME_DIRECTORY=$work CALLS=$work/calls FREE_GB AFTER_PRUNE_GB='' DOCKER_ACTIVE=1 STOP_EXIT=0 POWERSHELL_EXIT=0
mkdir "$work/bin"
fake() {
  printf '#!%s\n%s\n' "$BASH" "$2" >"$work/bin/$1"
  chmod +x "$work/bin/$1"
}
# shellcheck disable=SC2016 # the fakes expand these when they run
{
  fake df 'gb=$FREE_GB; grep -q prune "$CALLS" && gb=${AFTER_PRUNE_GB:-$gb}; printf "Avail\n%s\n" $((gb * 1024 ** 3))'
  fake docker 'echo "docker $*" >>"$CALLS"'
  fake systemctl 'case "$*" in *is-active*) [ "$DOCKER_ACTIVE" = 1 ] ;; *) echo "systemctl $*" >>"$CALLS"; exit "$STOP_EXIT" ;; esac'
  fake powershell.exe 'grep -q "could not be stopped" && echo notify-failed >>"$CALLS" || echo notify >>"$CALLS"; exit "$POWERSHELL_EXIT"'
}
export PATH="$work/bin:$PATH"

check() {
  local name=$1 want=$2 got
  : >"$CALLS"
  bash -euo pipefail "$guard" >/dev/null
  got=$(paste -sd, "$CALLS")
  [ "$got" = "$want" ] || { echo "FAIL $name: want '$want', got '$got'" >&2; exit 1; }
  echo "ok $name"
}

prune='docker volume prune --force,docker builder prune --force'
stop='systemctl stop docker.socket docker.service'
FREE_GB=50 check "leaves Docker alone with 50 GB free" ""
FREE_GB=49 check "prunes and warns below 50 GB" "$prune,notify"
FREE_GB=20 check "keeps pruning without a second warning" "$prune"
FREE_GB=19 AFTER_PRUNE_GB=30 check "keeps Docker when pruning frees enough" "$prune"
FREE_GB=19 check "stops Docker and warns below 20 GB" "$prune,$stop,notify"
DOCKER_ACTIVE=0 FREE_GB=5 check "keeps Docker stopped without a second warning" "$stop"
DOCKER_ACTIVE=0 FREE_GB=30 check "does not start a stopped Docker to prune" "notify"
FREE_GB=200 check "is quiet once there is space again" ""
POWERSHELL_EXIT=1 FREE_GB=19 check "stops Docker when the warning fails" "$prune,$stop,notify"
FREE_GB=200 check "resets" ""
STOP_EXIT=1 FREE_GB=19 check "says so when Docker cannot be stopped" "$prune,$stop,notify-failed"
