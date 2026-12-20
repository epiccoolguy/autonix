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
- Pin STT and TTS to local services only (`VOICEMODE_STT_BASE_URLS`, `VOICEMODE_TTS_BASE_URLS`), so a missing service fails rather than falling back to OpenAI. Keep `OPENAI_API_KEY` unset.
- STT: whisper.cpp `whisper-server` from nixpkgs with the `base.en` model (hash-pinned), a Darwin-only launchd agent on port 2022 in `home/miguel.nix`. Under the same memory pressure it transcribed a test clip in 0.2-0.3 s per request, against 60-486 s for Parakeet 0.6B and over 300 s for Whisper large-v3-turbo 4-bit on mlx-audio. `base.en` is English-only; Parakeet covered 25 languages.
- TTS: Kokoro on mlx-audio (port 8890). The mlx-audio service is installed by VoiceMode (`uvx --from voice-mode==9.2.2 voicemode service install mlx-audio`, a launchd agent), not from nix: its pinned dependency set moves faster than nixpkgs, the same reason agent CLIs come from Homebrew.
- Turn on VoiceMode's control channel, so speech can be cut with `uvx --from voice-mode==9.2.2 voicemode control skip-forward` (bindable to a key later).
- Claude-only: Codex, Vibe and agy have no voice integration, so the spoken-reply rule lives in `home/claude/CLAUDE.md`.

## Alternatives

- Built-in `/voice` plus a `say` Stop hook: no install, but STT is cloud and replies are read in full.
- Kokoro-FastAPI for TTS: a torch CPU stack and a source checkout (not on PyPI).
- STT on mlx-audio (Parakeet or Whisper): one process for both directions, but minutes per request under memory pressure (above).
- AmphionLive for barge-in: revisit with 16 GB or more, or if its cloud API is acceptable.
- Pipecat with Silero VAD for local barge-in: a custom orchestrator to maintain; revisit if turn-based voice proves too slow.

## Consequences

- Voice works only on Apple Silicon Macs with the service installed; elsewhere `converse` fails instead of sending audio out.
- On 8 GB, mlx-audio competes with agent sessions for memory. Measured with 11-14 GB of swap in use: Kokoro TTS takes 3-6 s while its pages stay resident, 90-180 s once swapped out between turns, and over 10 minutes for the first request after a service restart; one stalled request blocks the queue behind it. TTS is the open bottleneck: revisit a lighter engine (Piper, or `say` behind an OpenAI-compatible shim) if it stays slow with fewer agent sessions open. `scripts/voice-smoke.sh` repeats the round trip without a microphone.
- Upgrading mlx-audio is VoiceMode's job: `uvx --from voice-mode==9.2.2 voicemode service install mlx-audio --force`.
- Version bumps are manual: change the `voice-mode==` pin in `home/miguel.nix` and in these commands.
