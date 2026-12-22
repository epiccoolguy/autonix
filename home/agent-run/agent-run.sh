# agent-run: start, follow and resume delegate agents as saved conversations.
# Each job lives in $AGENT_RUN_HOME/<job>/: agent, cwd, brief, session, pid, log, err, out, status.

state=${AGENT_RUN_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-run}
families=(claude codex gemini mistral)
# The host's agents (set by the Nix module); AGENT_RUN_AGENTS overrides them.
agents=${AGENT_RUN_AGENTS:-${host_agents-${families[*]} copilot}}
# Copilot's model for each family, so a Copilot-only host still gets reviews from three families.
copilot_model() {
  case $1 in
    claude) echo claude-opus-5.5 ;;
    codex) echo gpt-6.2-sol ;;
    gemini) echo gemini-4-carbon ;;
  esac
}
api_keys=(ANTHROPIC_API_KEY OPENAI_API_KEY CODEX_API_KEY MISTRAL_API_KEY GEMINI_API_KEY GOOGLE_API_KEY)
marker="You are a delegate: do only this brief. Do not start other agents, delegates or reviews, and do not commit, push or open pull requests unless the brief says so."
limits='(usage|rate)[ _-]?limit|quota|exhausted|(status|code|error|http)[^0-9]{0,12}429|429 too many|unauthori[sz]ed|not (logged|signed) in|log ?in again|authentication (required|failed)|no authentication information|not authenticated|missing [a-z0-9_]*api_key'

die() {
  echo "agent-run: $*" >&2
  exit 2
}

usage() {
  cat >&2 <<EOF
usage:
  agent-run start <agent>[:<model>] [--cwd DIR] [--name NAME] [--fallback] -- <brief>
  agent-run start <agent> --resume <job> -- <follow-up>
  agent-run wait <job>... [--timeout SECONDS]
  agent-run review --from <agent> [--base REF] [--cwd DIR] [--risk TEXT]
  agent-run list [--running] | stop <job> | doctor | gc [--days 14]
agents: claude codex gemini mistral copilot; this host: $agents
EOF
  exit 2
}

# value <flag> <next-arg...>: the flag's value, or usage when it is missing.
value() {
  [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"
  echo "$2"
}

enabled() {
  local a
  for a in $agents; do
    command -v "$(cli "$a")" >/dev/null && echo "$a"
  done
}

cli() {
  case $1 in
    gemini) echo agy ;;
    mistral) echo vibe ;;
    claude | codex | copilot) echo "$1" ;;
    *) die "unknown agent: $1 (claude, codex, gemini, mistral or copilot)" ;;
  esac
}

uuid() {
  local u
  read -r u </proc/sys/kernel/random/uuid 2>/dev/null || u=$(uuidgen)
  echo "$u" | tr '[:upper:]' '[:lower:]'
}

# _exec <dir>: run the job's agent once in the foreground; saves the session as soon as it is known.
_exec() {
  local dir=$1 agent model session resume prompt rc=0 cmd=()
  agent=$(<"$dir/agent")
  model=${agent#*:}
  [ "$model" != "$agent" ] || model=
  agent=${agent%%:*}
  session=$(cat "$dir/session" 2>/dev/null || true)
  resume=$(cat "$dir/resume" 2>/dev/null || true)
  prompt="$(<"$dir/brief")"
  case $agent in
    claude)
      [ -n "$session" ] || { session=$(uuid); echo "$session" >"$dir/session"; }
      cmd=(claude -p --permission-mode bypassPermissions --output-format json)
      if [ -n "$resume" ]; then cmd+=(--resume "$session"); else cmd+=(--session-id "$session" -n "$(<"$dir/name")"); fi
      [ -z "$model" ] || cmd+=(--model "$model")
      "${cmd[@]}" "$prompt" >"$dir/log" 2>"$dir/err" || rc=$?
      jq -r '.result // empty' "$dir/log" >"$dir/out" 2>/dev/null || true
      ;;
    mistral)
      [ -n "$session" ] || { session=$(uuid); echo "$session" >"$dir/session"; }
      cmd=(vibe --trust --auto-approve --output text)
      if [ -n "$resume" ]; then cmd+=(--resume "$session"); else cmd+=(--session-id "$session"); fi
      [ -n "$resume" ] || [ -z "$model" ] || cmd+=(--model "$model")
      "${cmd[@]}" -p "$prompt" >"$dir/out" 2>"$dir/err" || rc=$?
      ;;
    copilot)
      [ -n "$session" ] || { session=$(uuid); echo "$session" >"$dir/session"; }
      cmd=(copilot -p "$prompt" --yolo --no-ask-user -s)
      if [ -n "$resume" ]; then cmd+=(--resume "$session"); else cmd+=(--session-id "$session" -n "$(<"$dir/name")"); fi
      [ -z "$model" ] || cmd+=(--model "$model")
      "${cmd[@]}" >"$dir/out" 2>"$dir/err" || rc=$?
      # Which models Copilot serves depends on the plan and the org's policy; let it pick instead.
      if [ "$rc" != 0 ] && [ -n "$model" ] && grep -qF "Model \"$model\" is not available" "$dir/err"; then
        echo "copilot:$model is not available on this account; retried with Copilot's automatic model" >>"$dir/skipped"
        echo copilot:auto >"$dir/agent"
        rc=0
        copilot -p "$prompt" --yolo --no-ask-user -s --resume "$session" --model auto >"$dir/out" 2>"$dir/err" || rc=$?
      fi
      ;;
    codex)
      cmd=(codex exec)
      [ -z "$resume" ] || cmd+=(resume "$session")
      cmd+=(--json --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check -o "$dir/out")
      [ -z "$model" ] || cmd+=(--model "$model")
      "${cmd[@]}" "$prompt" 2>"$dir/err" | tee "$dir/log" |
        jq --unbuffered -rR 'fromjson? | objects | select(.type == "thread.started") | .thread_id | strings' | save_session "$dir"
      rc=${PIPESTATUS[0]}
      ;;
    gemini)
      agy login --status >/dev/null 2>&1 || { echo "gemini: authentication required (agy is not signed in)" >"$dir/err"; return 1; }
      cmd=(agy -p "$prompt" --dangerously-skip-permissions --output-format stream-json)
      [ -z "$resume" ] || cmd+=(--conversation "$session")
      [ -z "$model" ] || cmd+=(--model "$model")
      "${cmd[@]}" 2>"$dir/err" | tee "$dir/log" |
        jq --unbuffered -rR 'fromjson? | objects | [.conversation_id, .result.conversation_id][] | strings' | save_session "$dir"
      rc=${PIPESTATUS[0]}
      jq -rRn '[inputs | fromjson? | objects | select(.event == "result") | .result.response] | last // empty' "$dir/log" >"$dir/out"
      ;;
  esac
  return "$rc"
}

# save_session <dir>: record each conversation id as it streams in, without closing the pipe early.
save_session() {
  local id
  while read -r id; do
    [ -n "$id" ] || continue
    [ "$id" = "$(cat "$1/session" 2>/dev/null)" ] || echo "$id" >"$1/session"
  done
}

# errors <dir>: the agent's stderr and the error events of its JSON output, never its answer
# or the code it read.
errors() {
  cat "$1/err" 2>/dev/null || true
  jq -cR 'fromjson? | objects
    | select(.type == "error" or .type == "turn.failed" or .event == "error" or .is_error == true
      or (.event == "result" and .result.status != "SUCCESS"))' "$1/log" 2>/dev/null || true
}

# limit_reason <dir>: the line saying the agent hit a usage limit or lost its sign-in.
limit_reason() {
  errors "$1" | { grep -iE "$limits" || true; } | tail -n1 | cut -c1-200
}

# _run <job>: detached worker; tries the agent, then the fallback agents while one is unavailable.
_run() {
  local dir=$state/$1 rc=1 next reason
  trap '[ -e "$dir/status" ] || echo "$rc" >"$dir/status"' EXIT
  export AGENT_RUN_JOB=$1
  unset AGENT_RUN_FROM AGENT_RUN_BUSY
  cd "$(<"$dir/cwd")" || { echo "no such directory: $(<"$dir/cwd")" >"$dir/err"; exit; }
  while :; do
    rc=0
    _exec "$dir" || rc=$?
    [ "$rc" -ne 0 ] || break
    reason=$(limit_reason "$dir")
    [ -n "$reason" ] || break
    echo "$(<"$dir/agent") skipped: $reason" >>"$dir/skipped"
    next=$(head -n1 "$dir/fallback" 2>/dev/null || true)
    [ -n "$next" ] || break
    sed -i 1d "$dir/fallback"
    echo "$next" >"$dir/agent"
    rm -f "$dir/session" "$dir/resume" "$dir/log" "$dir/err" "$dir/out"
  done
  echo "$rc" >"$dir/status"
}

alive() {
  kill -0 "$(cat "$1/pid" 2>/dev/null)" 2>/dev/null
}

start() {
  local agent=${1:-} cwd="" name="" resume="" fallback="" brief="" job dir a k unset=()
  [ -n "$agent" ] || usage
  shift
  cli "${agent%%:*}" >/dev/null
  while [ $# -gt 0 ]; do
    case $1 in
      --cwd) cwd=$(value "$@"); shift 2 ;;
      --name) name=$(value "$@"); shift 2 ;;
      --resume) resume=$(value "$@"); shift 2 ;;
      --fallback) fallback=1; shift ;;
      --) shift; brief="$*"; break ;;
      -*) die "unknown option: $1" ;;
      *) brief="$*"; break ;;
    esac
  done
  [ -n "$brief" ] || die "no brief given"
  [ -z "$cwd" ] || cwd=$(cd "$cwd" && pwd) || die "no such directory: $cwd"

  case " $agents " in *" ${agent%%:*} "*) ;; *) die "${agent%%:*} is not enabled on this host (enabled: $agents)" ;; esac
  if [ -n "$resume" ]; then
    job=$resume
    dir=$state/$job
    [ -d "$dir" ] || die "no such job: $job"
    [ "${agent%%:*}" = "$(cut -d: -f1 "$dir/agent")" ] || die "job $job ran $(<"$dir/agent"), not ${agent%%:*}"
    [ -s "$dir/session" ] || die "job $job has no saved conversation"
    [ -e "$dir/status" ] || ! alive "$dir" || die "job $job is still running"
    rm -f "$dir/status" "$dir/skipped" "$dir/fallback"
    echo 1 >"$dir/resume"
  else
    job=$(date +%Y%m%d-%H%M%S)-${agent%%:*}-$(uuid | cut -c1-8)
    dir=$state/$job
    mkdir -p "$dir"
    echo "$agent" >"$dir/agent"
    echo "${name:-delegate:$job}" >"$dir/name"
    echo "${cwd:-$PWD}" >"$dir/cwd"
    if [ -n "$fallback" ]; then
      # Other families first; the caller's own family only as the last resort.
      {
        for a in $(enabled); do
          case " ${agent%%:*} ${AGENT_RUN_FROM:-} ${AGENT_RUN_BUSY:-} " in *" $a "*) ;; *) echo "$a" ;; esac
        done
        case " ${agent%%:*} ${AGENT_RUN_BUSY:-} " in
          *" ${AGENT_RUN_FROM:-none} "*) ;;
          *) [[ " $(enabled | tr '\n' ' ') " != *" ${AGENT_RUN_FROM:-none} "* ]] || echo "$AGENT_RUN_FROM" ;;
        esac
      } >"$dir/fallback"
    fi
  fi
  [ -z "$cwd" ] || echo "$cwd" >"$dir/cwd"
  printf '%s\n\n%s\n' "$marker" "$brief" >"$dir/brief"
  rm -f "$dir/log" "$dir/err" "$dir/out"

  for k in "${api_keys[@]}"; do unset+=(-u "$k"); done
  # Job control gives the worker its own process group, so it outlives the caller and stop can kill it whole.
  set -m
  env "${unset[@]}" "$0" _run "$job" </dev/null >/dev/null 2>&1 &
  echo $! >"$dir/pid"
  set +m
  echo "$job"
}

# wait_jobs <job>... [--timeout N]: report each job in turn; the exit code is the first failure's.
wait_jobs() {
  local jobs=() timeout=240 job rc=0 r
  while [ $# -gt 0 ]; do
    case $1 in
      --timeout) timeout=$(value "$@"); shift 2 ;;
      -*) die "unknown option: $1" ;;
      *) jobs+=("$1"); shift ;;
    esac
  done
  [ ${#jobs[@]} -gt 0 ] || usage
  [[ $timeout =~ ^[0-9]+$ ]] || die "--timeout needs a number of seconds"
  for job in "${jobs[@]}"; do [ -d "$state/$job" ] || die "no such job: $job"; done
  for job in "${jobs[@]}"; do
    r=0
    wait_one "$job" "$timeout" || r=$?
    [ "$rc" != 0 ] || rc=$r
  done
  return "$rc"
}

wait_one() {
  local job=$1 timeout=$2 dir
  dir=$state/$job
  [ -d "$dir" ] || die "no such job: $job"
  while [ ! -e "$dir/status" ] && [ "$timeout" -gt 0 ] && alive "$dir"; do
    sleep 2
    timeout=$((timeout - 2))
  done
  if [ ! -e "$dir/status" ]; then
    if alive "$dir"; then
      echo "running: $job ($(<"$dir/agent"))"
      return 124
    fi
    echo 1 >"$dir/status"
    echo "worker died without a result" >>"$dir/err"
  fi
  cat "$dir/skipped" 2>/dev/null || true
  cat "$dir/out" 2>/dev/null || true
  echo "--- $job: $(<"$dir/agent"), exit $(<"$dir/status"), conversation $(cat "$dir/session" 2>/dev/null || echo none); resume with: agent-run start $(cut -d: -f1 "$dir/agent") --resume $job -- <follow-up>"
  [ "$(<"$dir/status")" = 0 ] || errors "$dir" | tail -n 20 >&2
  return "$(<"$dir/status")"
}

default_base() {
  local head b
  if head=$(git -C "$1" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null); then
    echo "$head"
    return
  fi
  for b in origin/main origin/master main master; do
    git -C "$1" rev-parse --verify -q "$b" >/dev/null && { echo "$b"; return; }
  done
  die "cannot find the default branch; pass --base"
}

review() {
  local from="" base="" cwd=$PWD risk="" brief a have others=()
  while [ $# -gt 0 ]; do
    case $1 in
      --from) from=$(value "$@"); shift 2 ;;
      --base) base=$(value "$@"); shift 2 ;;
      --cwd) cwd=$(value "$@"); shift 2 ;;
      --risk) risk=$(value "$@"); shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$from" ] || die "review needs --from <your agent>"
  cli "$from" >/dev/null
  [ -n "$base" ] || base=$(default_base "$cwd")
  brief="Review the changes on this branch against $base (\`git diff $base...HEAD\`, plus uncommitted changes if any). Read surrounding code as needed. Report only material defects, most severe first: P0-P3 severity, file:line, the defect, a concrete failure scenario and the fix. If there are none, say so. Do not edit files."
  [ -z "$risk" ] || brief+=" Act as an adversarial reviewer and challenge this risk: $risk"
  # Each other family, natively or through Copilot's model for it.
  have=" $(enabled | tr '\n' ' ')"
  for a in "${families[@]}"; do
    [ "$a" != "$from" ] || continue
    if [[ $have == *" $a "* ]]; then
      others+=("$a")
    elif [[ $have == *" copilot "* ]] && [ -n "$(copilot_model "$a")" ]; then
      others+=("copilot:$(copilot_model "$a")")
    fi
  done
  [ ${#others[@]} -gt 0 ] || die "no other agent is available to review"
  others=("${others[@]:0:3}")
  for a in "${others[@]}"; do
    AGENT_RUN_FROM=$from AGENT_RUN_BUSY="$(printf '%s\n' "${others[@]}" | cut -d: -f1 | tr '\n' ' ')" start "$a" --cwd "$cwd" --name "review:$from:$(basename "$cwd")" --fallback -- "$brief"
  done
}

# list [--running]: every job, or only the running ones (cheap: finished jobs are skipped unread).
list() {
  local dir s running=""
  [ "${1:-}" != --running ] || running=1
  for dir in "$state"/*/; do
    [ -d "$dir" ] || continue
    [ -z "$running" ] || [ ! -e "$dir/status" ] || continue
    if [ -e "$dir/status" ]; then s="exit $(<"$dir/status")"; elif alive "$dir"; then s=running; else s=dead; fi
    [ -z "$running" ] || [ "$s" = running ] || continue
    printf '%s\t%s\t%s\t%s\t%s\n' "$(basename "$dir")" "$(<"$dir/agent")" "$s" "$(cat "$dir/session" 2>/dev/null)" "$(<"$dir/cwd")"
  done
}

stop() {
  local dir pid
  [ -n "${1:-}" ] || usage
  dir=$state/$1
  [ -d "$dir" ] || die "no such job: $1"
  [ ! -e "$dir/status" ] || return 0
  pid=$(<"$dir/pid")
  kill -- "-$pid" 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    kill -0 -- "-$pid" 2>/dev/null || break
    sleep 1
  done
  kill -KILL -- "-$pid" 2>/dev/null || true
  echo 143 >"$dir/status"
}

# gc [--days N]: forget jobs that finished, or whose worker died, over N days ago (a running job
# has no status file). The agents keep their conversations.
gc() {
  local days=14 f dir
  while [ $# -gt 0 ]; do
    case $1 in
      --days) days=$(value "$@"); shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ $days =~ ^[0-9]+$ ]] || die "--days needs a number"
  [ -d "$state" ] || return 0
  find "$state" -mindepth 2 -maxdepth 2 \( -name status -o -name pid \) -mmin "+$((days * 1440))" -print0 |
    while IFS= read -r -d '' f; do
      dir=${f%/*}
      # Recheck now: a resume may have restarted the job since find saw it.
      if [ -e "$dir/status" ]; then [ "$f" = "$dir/status" ] || continue; else alive "$dir" && continue; fi
      [ -n "$(find "$f" -mmin "+$((days * 1440))")" ] && rm -rf -- "$dir"
    done
}

doctor() {
  local a k bad=0
  for k in "${api_keys[@]}"; do
    [ -z "${!k:-}" ] || { echo "$k is set: agents would bill per token instead of using your subscription"; bad=1; }
  done
  for a in $agents; do
    command -v "$(cli "$a")" >/dev/null || { echo "$a: $(cli "$a") is not installed"; bad=1; continue; }
    case $a in
      claude) claude auth status 2>/dev/null | jq -e '.loggedIn and .authMethod == "claude.ai"' >/dev/null || { echo "claude: not signed in with a subscription"; bad=1; } ;;
      codex) codex login status 2>&1 | grep -q ChatGPT || { echo "codex: not signed in with ChatGPT"; bad=1; } ;;
      copilot) copilot sessions list --remote --limit 1 >/dev/null 2>&1 || { echo "copilot: not signed in (copilot login)"; bad=1; } ;;
      gemini) agy login --status >/dev/null 2>&1 || { echo "gemini: agy is not signed in"; bad=1; } ;;
      mistral) jq -e '.mechanism == "oidc"' "$HOME/.vibe/auth_mechanism.json" >/dev/null 2>&1 || { echo "mistral: not signed in with a Mistral account"; bad=1; } ;;
    esac
  done
  [ "$bad" = 1 ] || [ ! -t 1 ] || echo "agent-run: all agents ready"
  return "$bad"
}

sub=${1:-}
[ $# -eq 0 ] || shift
case $sub in
  start) start "$@" ;;
  wait) wait_jobs "$@" ;;
  review) review "$@" ;;
  list) list "$@" ;;
  stop) stop "$@" ;;
  doctor) doctor ;;
  gc) gc "$@" ;;
  _run) _run "$@" ;;
  *) usage ;;
esac
