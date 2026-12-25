#!/usr/bin/env bash
# Rewrites windows/lock.json for the versions in flake.lock. Run after `nix flake update`.
set -euo pipefail
cd "$(dirname "$0")/.."

lock=windows/lock.json
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[ -s "$lock" ] || echo '{}' >"$lock"

pin() {
  local name=$1 entry url hash
  entry=$(jq -c --arg n "$name" '.[$n]' "$tmp/wanted")
  url=$(jq -r '.url // empty' <<<"$entry")
  if [ -n "$url" ]; then
    hash=$(jq -r --arg n "$name" --arg u "$url" '.[$n] | select(.url == $u) | .sha256' "$lock")
    if [ -z "$hash" ]; then
      # A Windows build can lag its release; keep the previous pin rather than block the update.
      if ! curl -fsSL --retry 3 -o "$tmp/$name" "$url"; then
        echo "::warning::$name: $url is not available; keeping the previous pin" >&2
        jq -e -c --arg n "$name" '{($n): .[$n]} | select(.[$n])' "$lock" >"$tmp/$name.json"
        return
      fi
      hash=$(sha256sum "$tmp/$name" | cut -d' ' -f1)
    fi
    entry=$(jq -c --arg h "$hash" '. + {sha256: $h}' <<<"$entry")
  fi
  jq -n -c --arg n "$name" --argjson e "$entry" '{($n): $e}' >"$tmp/$name.json"
}

nix eval --json .#windowsTools >"$tmp/wanted"
pids=()
for name in $(jq -r 'keys[]' "$tmp/wanted"); do
  pin "$name" &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
jq -s -S add "$tmp"/*.json >"$tmp/lock"
cat "$tmp/lock" >"$lock"
