#!/usr/bin/env bash
# Run in the main checkout before pulling the change that removes the two link targets.
set -euo pipefail
umask 077

cd "$(git rev-parse --show-toplevel)"
for file in config.toml rules/default.rules; do
  source="home/codex/$file"
  target="$HOME/.codex/$file"
  [[ -L "$target" && "$target" -ef "$source" ]] || continue
  git diff --cached --quiet -- "$source"

  backup=$(mktemp "$target.before-autonix.XXXXXX")
  cp "$source" "$backup"
  echo "Saved $backup"
  local_file=$(mktemp "$target.local.XXXXXX")
  if [[ "$file" == rules/default.rules ]]; then
    # Keep interactive additions only. The old shared rules allowed every git push.
    git show "HEAD:$source" | awk 'FILENAME == "-" { shared[$0]=1; next } !($0 in shared)' - "$backup" > "$local_file"
  else
    cp "$backup" "$local_file"
  fi
  cmp "$source" "$backup"
  mv -T "$local_file" "$target"
  cmp "$source" "$backup"
  git restore --worktree -- "$source"
done
