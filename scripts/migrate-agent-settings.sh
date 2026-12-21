#!/usr/bin/env bash
# Run in the main checkout before pulling changes to the old symlink targets.
set -euo pipefail
umask 077

cd "$(git rev-parse --show-toplevel)"
migrate_settings() {
  local source=$1 target=$2 backup local_file
  [[ -L "$target" && "$target" -ef "$source" ]] || return 0
  git diff --cached --quiet -- "$source"

  backup=$(mktemp "$target.before-autonix.XXXXXX")
  cp "$source" "$backup"
  echo "Saved $backup"
  local_file=$(mktemp "$target.local.XXXXXX")
  if [[ "$source" == home/codex/rules/default.rules ]]; then
    # Keep interactive additions only. The old shared rules allowed every git push.
    git show "HEAD:$source" | awk 'FILENAME == "-" { shared[$0]=1; next } !($0 in shared)' - "$backup" > "$local_file"
  else
    cp "$backup" "$local_file"
  fi
  cmp "$source" "$backup"
  mv -T "$local_file" "$target"
  cmp "$source" "$backup"
  git restore --worktree -- "$source"
}

migrate_settings home/codex/config.toml "$HOME/.codex/config.toml"
migrate_settings home/codex/rules/default.rules "$HOME/.codex/rules/default.rules"
migrate_settings home/vibe/config.toml "$HOME/.vibe/config.toml"
migrate_settings home/antigravity/settings.json "$HOME/.gemini/antigravity-cli/settings.json"
migrate_settings home/claude/settings.json "$HOME/.claude/settings.json"
