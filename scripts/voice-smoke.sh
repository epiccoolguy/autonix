#!/usr/bin/env bash
set -euo pipefail

base_url="${VOICE_BASE_URL:-http://127.0.0.1:8890/v1}"
base_url="${base_url%/}"
stt_model="${VOICE_STT_MODEL:-mlx-community/parakeet-tdt-0.6b-v3}"
timeout="${VOICE_TIMEOUT:-600}"
phrase="Run the tests and summarize the failures."

if ! curl -fsS --max-time 5 "${base_url}/models" >/dev/null; then
  echo "FAIL: speech service did not answer ${base_url}/models within 5s" >&2
  exit 1
fi

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
wav="${tmpdir}/speech.wav"
stt_json="${tmpdir}/stt.json"

tts_payload=$(jq -nc --arg input "$phrase" \
  '{model: "mlx-community/Kokoro-82M-bf16", input: $input, voice: "af_heart", response_format: "wav"}')

if ! tts_s=$(curl -fsS --max-time "$timeout" \
  -H 'Content-Type: application/json' \
  -d "$tts_payload" \
  -o "$wav" \
  -w '%{time_total}' \
  "${base_url}/audio/speech"); then
  echo "FAIL: TTS request to ${base_url}/audio/speech failed" >&2
  exit 1
fi

if [ ! -s "$wav" ]; then
  echo "FAIL: TTS returned empty audio" >&2
  exit 1
fi

if ! stt_s=$(curl -fsS --max-time "$timeout" \
  --form-string "model=${stt_model}" \
  --form-string "response_format=json" \
  -F "file=@${wav};type=audio/wav" \
  -o "$stt_json" \
  -w '%{time_total}' \
  "${base_url}/audio/transcriptions"); then
  echo "FAIL: STT request to ${base_url}/audio/transcriptions failed" >&2
  exit 1
fi

if ! transcript=$(jq -er '.text | strings' "$stt_json"); then
  echo "FAIL: STT response missing string .text field" >&2
  exit 1
fi

printf 'transcript: %s\ntts_s: %s\nstt_s: %s\n' "$transcript" "$tts_s" "$stt_s"

lower=$(printf '%s' "$transcript" | tr '[:upper:]' '[:lower:]')
if ! grep -Fqw 'tests' <<< "$lower" || ! grep -Fqw 'failures' <<< "$lower"; then
  echo 'FAIL: transcript does not contain both "tests" and "failures"' >&2
  exit 1
fi
