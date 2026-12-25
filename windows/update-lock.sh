#!/usr/bin/env bash
# Rewrites windows/lock.json and vibe-requirements.txt for the versions in flake.lock.
# Run after `nix flake update`. A Windows build can lag its release; its previous pin then stays.
set -euo pipefail
cd "$(dirname "$0")/.."

lock=windows/lock.json
requirements=windows/vibe-requirements.txt
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

uv() { nix run --inputs-from . nixpkgs#uv -- --no-config "$@"; }

pin_download() {
  local name=$1 url=$2 hash
  hash=$(jq -r --arg n "$name" --arg u "$url" '.[$n] | select(.url == $u) | .sha256' "$lock")
  if [ -z "$hash" ]; then
    curl -fsSL --retry 3 -o "$tmp/$name" "$url" || return
    hash=$(sha256sum "$tmp/$name" | cut -d' ' -f1)
  fi
  jq -c --arg n "$name" --arg h "$hash" '{($n): (.[$n] + {sha256: $h})}' "$tmp/wanted" >"$tmp/$name.json"
}

pin_vibe() {
  local version python
  version=$(jq -r .vibe.version "$tmp/wanted")
  if [ "$version" = "$(jq -r .vibe.version "$lock")" ]; then
    jq -c '{vibe}' "$lock" >"$tmp/vibe.json"
    return
  fi
  # The pinned uv installs this Python, so when uv lags, only the previous one is sure to be known.
  if [ -f "$tmp/uv.json" ]; then
    python=$(uv python list 3.14 --only-downloads --output-format json | jq -er '.[0].version') || return
  else
    python=$(jq -r .vibe.python "$lock")
  fi
  uv pip compile --quiet --no-header --generate-hashes --only-binary :all: \
    --default-index https://pypi.org/simple --python-platform x86_64-pc-windows-msvc \
    --python-version "$python" - <<<"mistral-vibe==$version" >"$tmp/partial" || return
  mv "$tmp/partial" "$tmp/requirements"
  jq -n -c --arg v "$version" --arg p "$python" '{vibe: {version: $v, python: $p}}' >"$tmp/vibe.json"
}

nix eval --json .#lib.windowsTools >"$tmp/wanted"
lagging() { echo "::warning::$1: no Windows build of the new version; keeping the previous pin" >&2; }
# First, because pin_vibe depends on the outcome.
pin_download uv "$(jq -r .uv.url "$tmp/wanted")" || lagging uv
declare -A pids
while IFS=$'\t' read -r name url; do
  case "$name" in
    uv) continue ;;
    vibe) pin_vibe & ;;
    *) pin_download "$name" "$url" & ;;
  esac
  pids[$name]=$!
done < <(jq -r 'to_entries[] | [.key, .value.url // ""] | @tsv' "$tmp/wanted")
for name in "${!pids[@]}"; do
  wait "${pids[$name]}" || lagging "$name"
done
# Tools without a new pin keep their entry; tools dropped from tools.nix lose it.
jq -s -S --slurpfile old "$lock" --slurpfile wanted "$tmp/wanted" \
  '($old[0] + add) | with_entries(select(.key | in($wanted[0])))' "$tmp"/*.json >"$tmp/lock"
# Written together at the end, so an interrupted run leaves a matching pair.
if [ -f "$tmp/requirements" ]; then cp "$tmp/requirements" "$requirements"; fi
cp "$tmp/lock" "$lock"
