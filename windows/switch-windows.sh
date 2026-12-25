# Applies the agents' settings and installs the tools pinned in lock.json for the Windows user,
# without administrator rights. Each version gets its own directory, because Windows can't replace
# a running .exe.
exec 9>/tmp/switch-windows.lock
flock 9

"$SETTINGS"

root="$WINDOWS_HOME/.local/share/autonix"
system32=/mnt/c/Windows/System32
mkdir -p "$root"
# Windows programs can't start in a WSL directory.
cd "$root"

matches() { echo "$2  $1" | sha256sum --check --status 2>/dev/null; }

install_tool() {
  local name=$1 version=$2 url=$3 sha256=$4
  local dir="$name/$version-${sha256:0:8}" staging="$name/.staging"
  case "$url" in
    # An agent started without the variables below may have updated itself in place.
    *.exe) matches "$dir/$name.exe" "$sha256" && { echo "${dir#*/}" >"$name/version"; return; } ;;
    *) [ -d "$dir" ] && { echo "${dir#*/}" >"$name/version"; return; } ;;
  esac
  echo "switch-windows: installing $name $version"
  rm -rf "$staging"
  mkdir -p "$staging"
  curl -fsSL --retry 3 -o "$staging/download" "$url" || return
  matches "$staging/download" "$sha256" || { echo "switch-windows: $url does not match its pin" >&2; return 1; }
  case "$url" in
    *.exe)
      mkdir -p "$dir"
      # Windows can rename a running program, but not overwrite it.
      if [ -e "$dir/$name.exe" ]; then mv "$dir/$name.exe" "$dir/$name.exe.$(date +%s).old" || return; fi
      mv "$staging/download" "$dir/$name.exe" || return
      ;;
    *)
      # Git's archive has links into /proc, which Windows can't create; its bash provides them itself.
      "$system32/tar.exe" -xf "$staging/download" -C "$staging" --exclude 'dev/*' --exclude etc/mtab || return
      rm "$staging/download"
      mv -T "$staging" "$dir" || return
      ;;
  esac
  echo "${dir#*/}" >"$name/version"
}

pids=()
while IFS=$'\t' read -r name version url sha256; do
  install_tool "$name" "$version" "$url" "$sha256" &
  pids+=($!)
done < <(jq -r 'to_entries[] | select(.value.url) | [.key, .value.version, .value.url, .value.sha256] | @tsv' "$LOCK")
failed=
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
[ -z "$failed" ] || { echo "switch-windows: an install failed; run it again" >&2; exit 1; }

# A virtual environment can't move, so it is built in place and `version` marks it complete.
python=$(jq -r .vibe.python "$LOCK")
vibe="$(jq -r .vibe.version "$LOCK")-$({ echo "$python"; cat "$REQUIREMENTS"; } | sha256sum | cut -c1-8)"
if [ "$(cat vibe/version 2>/dev/null)" != "$vibe" ]; then
  echo "switch-windows: installing vibe $vibe"
  uv() { "./uv/$(cat uv/version)/uv.exe" --no-config "$@" </dev/null; }
  mkdir -p "vibe/$vibe/bin"
  cat "$REQUIREMENTS" >"vibe/$vibe/requirements.txt"
  uv venv --quiet --clear --managed-python --python "$python" "vibe/$vibe/venv"
  uv pip install --quiet --python "vibe/$vibe/venv" --require-hashes --only-binary :all: \
    --default-index https://pypi.org/simple -r "vibe/$vibe/requirements.txt"
  # On PATH without the environment's python.exe. vibe starts vibe-app-server from its own directory.
  cp "vibe/$vibe/venv/Scripts/"vibe*.exe "vibe/$vibe/bin/"
  echo "$vibe" >vibe/version
fi

"$system32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -NonInteractive \
  -EncodedCommand "$(iconv -t UTF-16LE "$ENVIRONMENT_PS1" | base64 -w0)" </dev/null

# Windows refuses to rename the directory of a running program, so a version in use stays until next time.
for marker in */version; do
  tool=${marker%/version}
  for dir in "$tool"/*/; do
    dir=${dir%/}
    case "${dir#*/}" in current | "$(cat "$marker")") continue ;; esac
    if mv -T "$dir" "$tool/.old" 2>/dev/null; then rm -rf "$tool/.old"; fi
  done
done
