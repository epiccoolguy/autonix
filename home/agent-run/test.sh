# Behaviour test for agent-run with stub agent CLIs. Usage: agent-run-test.sh <agent-run>
set -euo pipefail
agent_run=$(realpath "$1")
cd "$(mktemp -d)"
export HOME=$PWD AGENT_RUN_HOME=$PWD/state AGENT_RUN_MODELS='{}'
# The behaviour under test, not the profile the binary was built for.
export AGENT_RUN_AGENTS="claude codex gemini mistral copilot" ANTHROPIC_API_KEY=leak OPENAI_API_KEY=leak
mkdir -p bin calls work
export PATH=$PWD/bin:$PATH

# Each stub logs its arguments and whether an API key leaked, then answers in its CLI's format.
stub() {
  cat >"bin/$1" <<EOF
#!$(command -v bash)
name=$1
$(cat)
EOF
  chmod +x "bin/$1"
}
common='printf "%s\n" "$@" >"$HOME/calls/$name.$$"; pwd >"$HOME/calls/$name.cwd"; [ -z "${ANTHROPIC_API_KEY:-}${OPENAI_API_KEY:-}" ] || echo leaked >>"$HOME/calls/$name.$$"
if [ -n "${STUB_FAIL:-}" ] && [ "$STUB_FAIL" = "$name" ]; then echo "You have hit your usage limit" >&2; exit 1; fi'
stub claude <<EOF
$common
if [ -n "\${STUB_BADANSWER:-}" ]; then
  echo '{"type":"result","is_error":false,"result":"fixed the 429 quota handling, unauthorized users too"}'; exit 1
fi
echo '{"type":"result","is_error":false,"result":"claude-answer"}'
EOF
stub vibe <<EOF
$common
echo vibe-answer
EOF
stub codex <<EOF
$common
out=; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && out=\$2; shift; done
echo '{"type":"thread.started","thread_id":"codex-thread-1"}'
if [ -n "\${STUB_CRASH:-}" ]; then
  echo '{"type":"item.completed","item":{"type":"command_execution","aggregated_output":"if status == 429: quota exhausted"}}'
  echo "segfault" >&2; exit 3
fi
echo codex-answer >"\$out"
EOF
stub copilot <<EOF
$common
if [ "\${1:-}" = sessions ]; then echo "unrecognized subcommand 'list'" >&2; exit 1; fi
for a; do [ "\$a" != "\${STUB_NOMODEL:-none}" ] || { echo "Execution failed: Model \"\$a\" is not available." >&2; exit 1; }; done
echo copilot-answer
EOF
stub agy <<EOF
[ "\$1" != login ] || exit 0
$common
echo \$\$ >"\$HOME/calls/agy.pid"
echo '{"event":"init","conversation_id":"agy-conv-1"}'
sleep "\${STUB_SLEEP:-0}"
if [ -n "\${STUB_EMPTYID:-}" ]; then echo '{"event":"result","result":{"conversation_id":"","status":"ERROR"}}'; exit 1; fi
echo '{"event":"result","conversation_id":"agy-conv-1","result":{"response":"agy-answer\\nsecond line\\n"}}'
EOF

fail() { echo "FAIL: $*" >&2; exit 1; }
calls() { cat calls/"$1".*; }
reset() { rm -f calls/*.*; }

# A job runs detached, gets the delegate marker, no API keys, and a saved conversation.
job=$("$agent_run" start claude --cwd work -- "do the thing")
out=$("$agent_run" wait "$job" --timeout 20)
grep -q claude-answer <<<"$out" || fail "claude answer missing: $out"
calls claude | grep -c >/dev/null -- '--permission-mode' || fail "claude not started without prompts"
calls claude | grep -c >/dev/null '^You are a delegate' || fail "delegate marker missing"
! calls claude | grep -c >/dev/null leaked || fail "API key reached the delegate"
session=$(cat "state/$job/session")
calls claude | grep -cx >/dev/null -- "$session" || fail "claude session id not passed"

# Resume continues exactly that conversation.
reset
"$agent_run" start claude --resume "$job" -- "follow up" >/dev/null
"$agent_run" wait "$job" --timeout 20 >/dev/null
calls claude | grep -A1 -x -- --resume | grep -cx >/dev/null -- "$session" || fail "claude resume lost the session"

# Two jobs in one worktree keep separate conversations.
a=$("$agent_run" start claude --cwd work -- one)
b=$("$agent_run" start claude --cwd work -- two)
"$agent_run" wait "$a" --timeout 20 >/dev/null
"$agent_run" wait "$b" --timeout 20 >/dev/null
[ "$(cat "state/$a/session")" != "$(cat "state/$b/session")" ] || fail "jobs share a conversation"

# Codex and Gemini report their own ids; resume passes them back.
reset
job=$("$agent_run" start codex --cwd work -- task)
out=$("$agent_run" wait "$job" --timeout 20)
grep -q codex-answer <<<"$out" || fail "codex answer missing: $out"
[ "$(cat "state/$job/session")" = codex-thread-1 ] || fail "codex thread id not saved"
"$agent_run" start codex --resume "$job" -- more >/dev/null
"$agent_run" wait "$job" --timeout 20 >/dev/null
calls codex | grep -A1 -x resume | grep -cx >/dev/null codex-thread-1 || fail "codex resume lost the thread"

# The id is saved before the run ends, so a stopped job can still be resumed; wait times out.
job=$(STUB_SLEEP=30 "$agent_run" start gemini --cwd work -- slow)
for _ in $(seq 20); do [ -s "state/$job/session" ] && break; sleep 0.5; done
[ "$(cat "state/$job/session")" = agy-conv-1 ] || fail "agy conversation id not saved while running"
rc=0; "$agent_run" wait "$job" --timeout 1 >/dev/null || rc=$?
[ "$rc" = 124 ] || fail "wait did not time out (rc $rc)"
pid=$(cat "state/$job/pid")
"$agent_run" stop "$job"
sleep 1
! kill -0 "$pid" 2>/dev/null || fail "stop left the worker running"
! kill -0 "$(cat calls/agy.pid)" 2>/dev/null || fail "stop left the agent running"
reset
"$agent_run" start gemini --resume "$job" -- again >/dev/null
out=$("$agent_run" wait "$job" --timeout 20)
grep -q agy-answer <<<"$out" || fail "agy resume answer missing: $out"
calls agy | grep -A1 -x -- --conversation | grep -cx >/dev/null agy-conv-1 || fail "agy resume lost the conversation"

# Fallback moves to another family and records the skip.
reset
job=$(STUB_FAIL=codex "$agent_run" start codex --cwd work --fallback -- task)
out=$("$agent_run" wait "$job" --timeout 20)
grep -q "^codex skipped: You have hit your usage limit" <<<"$out" || fail "skip reason not reported: $out"
grep -q claude-answer <<<"$out" || fail "fallback agent did not answer: $out"

# Reviews go to the three other families.
reset
jobs=$("$agent_run" review --from mistral --base HEAD --cwd work)
for j in $jobs; do "$agent_run" wait "$j" --timeout 20 >/dev/null; done
[ "$(for j in $jobs; do cat "state/$j/agent"; done | sort | tr '\n' ' ')" = "claude codex gemini " ] ||
  fail "review did not pick claude, codex and gemini"
! ls calls/vibe.* 2>/dev/null || fail "review asked the caller's own family"

# A reviewer with no spare family left still reports why it was skipped.
reset
jobs=$(AGENT_RUN_AGENTS="claude codex gemini mistral" STUB_FAIL=codex "$agent_run" review --from mistral --base HEAD --cwd work)
out=$(for j in $jobs; do "$agent_run" wait "$j" --timeout 20 2>/dev/null || true; done)
grep -q "^codex skipped:" <<<"$out" || fail "review skip not reported: $out"
[ "$(grep -c claude-answer <<<"$out")" = 1 ] || fail "a fallback doubled up on a busy reviewer: $out"

# Resuming from elsewhere keeps the job in its own worktree.
reset
mkdir -p work/sub
job=$("$agent_run" start claude --cwd work/sub -- first)
"$agent_run" wait "$job" --timeout 20 >/dev/null
"$agent_run" start claude --resume "$job" -- again >/dev/null
"$agent_run" wait --timeout 20 "$job" >/dev/null
[ "$(cat calls/claude.cwd)" = "$PWD/work/sub" ] || fail "resume moved the job to $(cat calls/claude.cwd)"
rc=0; "$agent_run" start codex --resume "$job" -- x 2>/dev/null || rc=$?
[ "$rc" = 2 ] || fail "resume with another agent was accepted"

# Bad invocations print usage instead of crashing.
for args in "wait" "start" "start claude --model x -- brief" "wait $job --timeout" "stop" "stop nope" "review"; do
  rc=0; "$agent_run" $args >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "'agent-run $args' exited $rc, not 2"
done

# A crash whose transcript merely mentions limits is a failure, not a skip.
reset
job=$(STUB_CRASH=1 "$agent_run" start codex --cwd work --fallback -- task)
rc=0; out=$("$agent_run" wait "$job" --timeout 20 2>/dev/null) || rc=$?
[ "$rc" = 3 ] || fail "crash exit not reported (rc $rc)"
! grep -q skipped <<<"$out" || fail "a crash was treated as a usage limit: $out"

# A worker killed without a result is reported dead, not running forever.
job=$(STUB_SLEEP=30 "$agent_run" start gemini --cwd work -- slow)
sleep 1
kill -KILL -- "-$(cat "state/$job/pid")"
rc=0; "$agent_run" wait "$job" --timeout 20 >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "dead worker not reported (rc $rc)"

# wait reports every job it is given.
a=$("$agent_run" start claude --cwd work -- one)
b=$("$agent_run" start mistral --cwd work -- two)
out=$("$agent_run" wait "$a" "$b" --timeout 20)
grep -q claude-answer <<<"$out" && grep -q vibe-answer <<<"$out" || fail "wait dropped a job: $out"

# An answer that discusses limits is not a usage limit.
job=$(STUB_BADANSWER=1 "$agent_run" start claude --cwd work --fallback -- task)
out=$("$agent_run" wait "$job" --timeout 20 2>/dev/null) || true
! grep -q skipped <<<"$out" || fail "answer text was taken for a usage limit: $out"

# A failed resume that reports an empty conversation id keeps the saved one.
job=$("$agent_run" start gemini --cwd work -- task)
"$agent_run" wait "$job" --timeout 20 >/dev/null
STUB_EMPTYID=1 "$agent_run" start gemini --resume "$job" -- again >/dev/null
"$agent_run" wait "$job" --timeout 20 >/dev/null 2>&1 || true
[ "$(cat "state/$job/session")" = agy-conv-1 ] || fail "empty id replaced the conversation"

# With every other family unavailable, a review fails instead of falling back to the caller's own.
reset
rc=0
jobs=$(AGENT_RUN_AGENTS="codex mistral" STUB_FAIL=codex "$agent_run" review --from mistral --base HEAD --cwd work)
out=$("$agent_run" wait $jobs --timeout 20 2>/dev/null) || rc=$?
grep -q "^codex skipped:" <<<"$out" || fail "review skip not reported: $out"
[ "$rc" = 1 ] || fail "review without a reviewer exited $rc, not 1: $out"
! ls calls/vibe.* 2>/dev/null || fail "review fell back to the caller's own family"

# Copilot runs as a saved, resumable session without prompts.
reset
out=$(env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY AGENT_RUN_AGENTS=copilot "$agent_run" doctor)
grep -q 'copilot: sign-in is checked when a job runs' <<<"$out" || fail "Copilot doctor reported a false sign-in result: $out"
job=$("$agent_run" start copilot --cwd work -- task)
out=$("$agent_run" wait "$job" --timeout 20)
grep -q copilot-answer <<<"$out" || fail "copilot answer missing"
calls copilot | grep -cx >/dev/null -- --yolo || fail "copilot not started without prompts"
id=$(cat "state/$job/session")
calls copilot | grep -cx >/dev/null -- "$id" || fail "copilot session not passed"
reset
"$agent_run" start copilot --resume "$job" -- again >/dev/null
"$agent_run" wait "$job" --timeout 20 >/dev/null
calls copilot | grep -cx >/dev/null -- --resume || fail "copilot not resumed"

# A Copilot-only host reviews in one fresh Copilot conversation on its default model.
reset
jobs=$(AGENT_RUN_AGENTS=copilot "$agent_run" review --from copilot --base HEAD --cwd work)
[ "$(wc -w <<<"$jobs")" = 1 ] || fail "copilot-only review did not start one reviewer: $jobs"
AGENT_RUN_AGENTS=copilot "$agent_run" wait $jobs --timeout 20 >/dev/null
! calls copilot | grep -cx >/dev/null -- --model || fail "review picked a model instead of the default"

# A model the account lacks counts as unavailable: --fallback moves on and says why.
job=$(AGENT_RUN_AGENTS="copilot claude" STUB_NOMODEL=some-model "$agent_run" start copilot:some-model --cwd work --fallback -- task)
out=$(AGENT_RUN_AGENTS="copilot claude" "$agent_run" wait "$job" --timeout 20 2>/dev/null) || true
grep -q '^copilot:some-model skipped: .*not available' <<<"$out" && grep -q claude-answer <<<"$out" || fail "unavailable model did not fall back: $out"

# A listed agent that is not installed does not hide the caller from review.
rm bin/copilot
jobs=$(AGENT_RUN_AGENTS="claude copilot" "$agent_run" review --from claude --base HEAD --cwd work) || fail "review found no reviewer"
[ "$(wc -w <<<"$jobs")" = 1 ] || fail "expected one self-review: $jobs"
"$agent_run" wait $jobs --timeout 20 >/dev/null

# Preferred models: the default tier, --deep, an explicit model wins, and no entry means no --model.
reset
export AGENT_RUN_MODELS='{"claude": {"default": "Pref Model (High)", "deep": "deep-model"}, "codex": {"default": null, "deep": null}}'
for args in "claude" "claude --deep" "claude:explicit --deep" "codex"; do
  reset
  job=$("$agent_run" start $args --cwd work -- task)
  "$agent_run" wait "$job" --timeout 20 >/dev/null
  case $args in
    claude) want="Pref Model (High)" ;;
    "claude --deep") want=deep-model ;;
    claude:explicit*) want=explicit ;;
    codex) want= ;;
  esac
  got=$(cat calls/"${args%%[: ]*}".[0-9]* | grep -A1 -x -- --model | tail -n1 || true)
  [ "$got" = "$want" ] || fail "'start $args' used model '$got', not '$want'"
done
jobs=$("$agent_run" review --from mistral --deep --base HEAD --cwd work)
"$agent_run" wait $jobs --timeout 20 >/dev/null
calls claude | grep -cx >/dev/null deep-model || fail "review --deep did not use the deep model"
export AGENT_RUN_MODELS='{}'

# Only the host's agents start.
rc=0; AGENT_RUN_AGENTS=copilot "$agent_run" start claude --cwd work -- x 2>/dev/null || rc=$?
[ "$rc" = 2 ] || fail "an agent outside the host's list started"

# gc forgets old finished jobs only.
old=$("$agent_run" start claude --cwd work -- x)
"$agent_run" wait "$old" --timeout 20 >/dev/null
touch -d '30 days ago' "state/$old/status"
new=$("$agent_run" start claude --cwd work -- y)
"$agent_run" wait "$new" --timeout 20 >/dev/null
"$agent_run" gc
[ ! -e "state/$old" ] && [ -e "state/$new" ] || fail "gc removed the wrong jobs"
# A long-dead worker's job goes; a long-running live one stays.
sleep 0 & dead=$!; wait "$dead"
for j in dead live; do
  mkdir -p "state/$j" && echo claude >"state/$j/agent" && echo "$PWD" >"state/$j/cwd"
done
echo "$dead" >state/dead/pid && echo $$ >state/live/pid
touch -d '30 days ago' state/dead/pid state/live/pid
"$agent_run" gc
[ ! -e state/dead ] && [ -e state/live ] || fail "gc misjudged unfinished jobs"
rm -rf state/live
mkdir -p state/live && echo claude >state/live/agent && echo "$PWD" >state/live/cwd && echo $$ >state/live/pid
[ "$("$agent_run" list --running | cut -f1)" = live ] || fail "list --running is wrong: $("$agent_run" list --running)"
rm -rf state/live
rc=0; "$agent_run" gc --bogus 2>/dev/null || rc=$?
[ "$rc" = 2 ] || fail "gc accepted an unknown option"

echo "agent-run: all behaviour checks passed"
