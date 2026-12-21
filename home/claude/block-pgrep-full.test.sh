#!/usr/bin/env bash
# Runs block-pgrep-full.sh against commands it must block (exit 2) and allow (exit 0).
hook="$(dirname "$0")/block-pgrep-full.sh"
fails=0
check() {
  printf '%s' "$2" | jq -Rs '{tool_input: {command: .}}' | bash "$hook" 2>/dev/null
  local rc=$?
  [ "$rc" = "$1" ] || { echo "FAIL (want $1, got $rc): $2"; fails=$((fails + 1)); }
}

while IFS= read -r c; do check 2 "$c"; done <<'EOF'
while pgrep -f codex-companion >/dev/null; do sleep 10; done
pgrep -fa vibe
pkill -f vibe-run
pgrep -u miguel --full node
x=$(pgrep -f foo)
sudo pkill -f foo
while command pgrep -f w; do sleep 1; done
env pgrep -f v
nohup pgrep -f v &
timeout 5 pgrep -f v
FOO=bar pgrep -f v
echo `pgrep -f v`
while [ -n "$(pgrep -f vibe-run.sh)" ]; do sleep 5; done
timeout 300 bash -c 'while pgrep -f x; do sleep 5; done'
pgrep -f>/dev/null worker
pgrep>/dev/null -f worker
pgrep -f 'x'
rg 'pgrep -f'
while pgrep -u "$USER" -f myapp; do sleep 1; done
pkill -u "$USER" -f nginx
pgrep -F "/run/app.pid" -f myapp
pgrep -u root >/dev/null -f foo
pgrep -u 'root' --full x
pgrep -d "a\"b" -f worker
sh -c "pgrep -u \"root\" -f myapp"
pgrep -P $(cat pid) -f myapp
pgrep -P $(cat $(pid)) -f myapp
pgrep -P $((1+2)) -f myapp
pgrep -l -format
/usr/bin/pgrep -f worker
EOF
check 2 $'# Gemini\'s review\nwhile pgrep -f \'agy-run.sh\'; do sleep 5; done'
check 2 $'pgrep \\\n  -f foo'

while IFS= read -r c; do check 0 "$c"; done <<'EOF'
grep -e 'pgrep timed out' -f patterns.txt run.log
grep -e "pgrep timed out" -f patterns.txt run.log
git -C /etc/nixos/.claude/worktrees/no-pgrep-wait-loops clean -fd
git worktree remove /x/no-pgrep-wait-loops -f
gh api repos/x/pulls -f head=worktree-no-pgrep-wait-loops -f base=master
gh api x -f s="pgrep \"app\"; true" -f e=1
git -C /etc/nixos/.claude/worktrees/fix-pgrep clean -fd
git worktree remove /x/fix-pgrep -f
gh api repos/x/pulls -f head=worktree-fix-pgrep -f base=master
git push origin fix-pgrep -f
git log -S pgrep --full-history
tail --pid=$(pgrep myapp) -f app.log
strace -p $(pgrep myapp) -f
ps -p `pgrep -d, myapp` -f
git commit -m "document pgrep's -f flag"
pgrep -x node
pkill node
git status
pgrep -l foo-file
pgrep -x node; ls -f
rg 'pgrep.*-f'
pgrep -x node >/tmp/f
git log --grep="pgrep[ ]-f"
pgrep foo | xargs -f
man pgrep
EOF
check 0 $'which pgrep\nrm -f /tmp/foo'

[ "$fails" = 0 ] && echo "all passed" || exit 1
