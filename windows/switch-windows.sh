# Installs the tools pinned in lock.json for the Windows user, without administrator rights.
# Each version gets its own directory, because Windows can't replace a running .exe.
root="$WINDOWS_HOME/.local/share/autonix"
system32=/mnt/c/Windows/System32
mkdir -p "$root"
# Windows programs can't start in a WSL directory.
cd "$root"

install_tool() {
  local name=$1 version=$2 url=$3 sha256=$4
  local dir="$name/$version" staging="$name/.staging"
  if [ ! -d "$dir" ]; then
    echo "switch-windows: installing $name $version"
    rm -rf "$staging"
    mkdir -p "$staging"
    curl -fsSL --retry 3 -o "$staging/download" "$url"
    echo "$sha256  $staging/download" | sha256sum --check --quiet
    case "$url" in
      *.exe) mv "$staging/download" "$staging/$name.exe" ;;
      *)
        # Git's archive has links into /proc, which Windows can't create; its bash provides them itself.
        "$system32/tar.exe" -xf "$staging/download" -C "$staging" --exclude 'dev/*' --exclude etc/mtab
        rm "$staging/download"
        ;;
    esac
    mv -T "$staging" "$dir"
  fi
  echo "$version" >"$name/version"
}

pids=()
while IFS=$'\t' read -r name version url sha256; do
  install_tool "$name" "$version" "$url" "$sha256" &
  pids+=($!)
done < <(jq -r 'to_entries[] | select(.value.url) | [.key, .value.version, .value.url, .value.sha256] | @tsv' "$LOCK")
for pid in "${pids[@]}"; do wait "$pid"; done

"$system32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -NonInteractive \
  -EncodedCommand "$(iconv -t UTF-16LE "$ENVIRONMENT_PS1" | base64 -w0)" </dev/null

./uv/current/uv.exe tool install --quiet --python 3.14 "mistral-vibe==$(jq -r .vibe.version "$LOCK")" </dev/null

# Windows refuses to rename the directory of a running program, so a version in use stays until next time.
for dir in */*/; do
  dir=${dir%/}
  case "${dir#*/}" in current | "$(cat "${dir%/*}/version")") continue ;; esac
  if mv -T "$dir" "$dir.old" 2>/dev/null; then rm -rf "$dir.old"; fi
done
