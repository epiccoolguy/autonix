# 0003. Local two-way voice for Claude Code

Status: accepted (prototype; live microphone turn not yet verified)

## Context

The owner wants to talk with the coding agent and hear it answer, at no extra cost and with audio kept on the machine where possible. The MacBook Air has an M2 and 8 GB of unified memory and usually runs several agent sessions.

Findings (2026-12-20, cross-checked by Claude, Codex, Mistral Vibe and Gemini):

- Claude Code's `/voice` is push-to-talk dictation only; audio is transcribed on Anthropic's servers. "Talk to Claude" voice calls (public beta since 2026-12-15) answer aloud, but only in Desktop and claude.ai/code, not the terminal.
- VoiceMode (mbailey/voicemode, MIT, 9.2.2) is the maintained local option: a Claude Code plugin with an MCP `converse` tool over OpenAI-compatible STT/TTS endpoints. It is turn-based: silence ends a turn, and speech is cut with `voicemode control skip-forward` or a media key, not by talking over it.
- Its Apple Silicon backend `mlx-audio` serves Whisper STT and Kokoro TTS from one process on port 8890. VoiceMode's installer pins mlx-audio's extras and changes them often (a torch pin fixed broken Kokoro renders on 2026-12-17).
- VoiceMode tries each provider URL in order and its default lists end at api.openai.com; there is no single local-only switch.
- Full-duplex (barge-in) options do not fit 8 GB: AmphionLive documents a 16 GB minimum; Haru-4B, Moshi and PersonaPlex need 16 GB or more and have no Claude Code integration; Duck Talk sends audio to Gemini Live. A custom Pipecat pipeline is the only local barge-in route.
- `kokoro-fastapi` is not on PyPI, so `uvx kokoro-fastapi` (suggested by several sources) does not work.

## Decision

- Run VoiceMode as a version-pinned user MCP server (`uvx --from voice-mode==9.2.2 voicemode`) in `home/miguel.nix`, only on Darwin. Not the plugin: its bundled `.mcp.json` runs `uv run` inside the plugin directory, which a nix store path makes read-only, and its sound-effect hooks would run on every tool call in every session. Not its skill either: it names the plugin's tool namespace (`mcp__voicemode__*`), while Home Manager registers `mcp__plugin_hm_voicemode__*`. Not `voicemode-mcp-launcher`: it bridges to a remote server when `VOICEMODE_MCP_URL` is set.
- Pin STT and TTS to the local mlx-audio service (`VOICEMODE_{STT,TTS}_BASE_URLS=http://127.0.0.1:8890/v1`), so a missing service fails rather than falling back to OpenAI. Keep `OPENAI_API_KEY` unset.
- STT uses Parakeet 0.6B on mlx-audio (`VOICEMODE_STT_MODEL`), about five times faster here than Whisper large-v3-turbo, with a 180 s local STT timeout instead of 60 s and no STT retries (mlx-audio serves one request at a time, so a retry queues a duplicate job).
- The mlx-audio service is installed by VoiceMode (`uvx --from voice-mode==9.2.2 voicemode service install mlx-audio`, a launchd agent), not from nix: its pinned dependency set moves faster than nixpkgs, the same reason agent CLIs come from Homebrew.
- Turn on VoiceMode's control channel, so speech can be cut with `uvx --from voice-mode==9.2.2 voicemode control skip-forward` (bindable to a key later).
- Claude-only: Codex, Vibe and agy have no voice integration, so the spoken-reply rule lives in `home/claude/CLAUDE.md`.

## Alternatives

- Built-in `/voice` plus a `say` Stop hook: no install, but STT is cloud and replies are read in full.
- whisper.cpp from nixpkgs plus Kokoro-FastAPI as two launchd agents: declarative, but two processes and a torch CPU stack on 8 GB, and Kokoro-FastAPI needs a source checkout.
- AmphionLive for barge-in: revisit with 16 GB or more, or if its cloud API is acceptable.
- Pipecat with Silero VAD for local barge-in: a custom orchestrator to maintain; revisit if turn-based voice proves too slow.

## Consequences

- Voice works only on Apple Silicon Macs with the service installed; elsewhere `converse` fails instead of sending audio out.
- On 8 GB, the models compete with agent sessions for memory. Measured on the M2 Air with about 12 GB of swap in use: warm Kokoro TTS 3-6 s for two sentences; warm STT 60 s with Parakeet 0.6B and over 300 s with Whisper large-v3-turbo 4-bit; both transcripts exact. Usable latency needs few concurrent agent sessions; `scripts/voice-smoke.sh` repeats the measurement without a microphone.
- Upgrading mlx-audio is VoiceMode's job: `uvx --from voice-mode==9.2.2 voicemode service install mlx-audio --force`.
- Version bumps are manual: change the `voice-mode==` pin in `home/miguel.nix` and in these commands.
