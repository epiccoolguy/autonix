#!/usr/bin/env bash
# PreToolUse hook for Bash: blocks pgrep/pkill with -f/--full. They match the shell running them,
# whose command line contains the pattern, so wait loops built on them never end.
# Matches a pgrep/pkill command and its arguments on one line, skipping quoted and $(...) arguments
# but never starting or ending inside one. A quoted or escaped flag (pgrep '-f') still passes:
# it guards against accidents, not evasion. Tests: block-pgrep-full.test.sh.
re='(?<![\w.=:-])p(grep|kill)[ \t<>](([^|;&()\\"`\x27\n]|\\[^\n]|\(([^()\n]|\([^()\n]*\))*\)|`[^`\n]*`|"([^"\\\n]|\\[^\n])*"|\x27[^\x27\n]*\x27)*[ \t])?(-[a-zA-Z]*f[a-zA-Z]*|--full)([\s;|&<>)`"\x27]|\\"|$)'
jq -e --arg re "$re" '.tool_input.command // "" | gsub("\\\\\n"; " ") | test($re)' >/dev/null || exit 0
cat >&2 <<'EOF'
Blocked: pgrep/pkill -f match the shell running them (its command line contains the pattern), so checks always succeed and wait loops never end. Run the job as its own background command and let it report when it ends, or keep its PID ($!) and wait on that. If the text only mentions it, reword it: in a search, pgrep[ ]-f matches the same text; in prose, write "pgrep's -f flag".
EOF
exit 2
