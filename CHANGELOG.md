# Changelog

## 0.3.0+3 — Studio implementation (draft)

- Removed Gemma, Moonshine and local LLM orchestration, model downloads and onboarding. Legacy saved records remain readable.
- Added installed-system-voice TTS, an explicit microphone activity gate, interruption recovery, bounded queues and same-user message grouping with a maximum wait.
- Added native chat cards/compact/overlay layouts, validated Twitch emotes and bounded image caching.
- Added a streaming workspace, encrypted settings, battery telemetry, scene previews and desktop FFmpeg capture with at most two local outputs.
- Added five-source cloud ingest, FFmpeg composition and up to ten outputs, with scoped tokens and encrypted destination storage.
- Added privately paired, authenticated Twitch chat control with per-command role checks, expiry and persisted replay counters.
- Added session/account fences for asynchronous chat and control actions, durable pairing revocation, and immediate dismissal of sensitive dialogs when locking.
- Added opt-in Clef-omni clip review, local audio health observations and bounded optional normalization.
- Added single-instance and split control/media Docker configurations, mutual TLS and an optional required-post-quantum cloudflared tunnel.
- Documented the native mobile encoder, same-phone multicamera, automatic person segmentation, additional chat providers and continuous monitoring work that remains.
- Added a roadmap with 28 proposed features and eight working names.

## Earlier unreleased Linux work

- Split Linux UI, media, and AI acceleration policies so unsupported video/compute backends are never coupled to Flutter rendering.
- Kept Crostini on the responsive X11 path after native Wayland stalled in device testing, and added a render-node-aware CPU fallback.
- Reserved half of the eight-vCPU VM for input, media, and Dart while allowing an explicit llvmpipe thread override.
- Coalesced Media Kit software-frame callbacks and reused OpenGL texture storage to prevent decoded frames and per-frame reallocations from starving input and paint work.
- Fixed the playback restart race that could rebuild the video surface after its controller had been released.
- Added safe double-click full-window playback without a native GTK surface resize and capped software playback to CPU-safe 30 FPS variants.
- Fixed Twitch IRC join readiness, live message parsing, Helix send receipts, outgoing local echo, message-ID deduplication, and Unicode/control-character validation.
- Reused encrypted Gemma SHA-256 attestations for unchanged files and added first-pass verification progress.
- Added responsive height/width breakpoints and exact 1500×930 ↔ 1920×1090 resize regression coverage.

## 0.2.0+2 — Linux and PulseMesh upgrade

- Added a complete Linux desktop project so `flutter run -d linux` is recognized.
- Defaulted Linux UI rendering to software mode without a command-line flag.
- Added native and Dart boot logs for the effective rendering policy.
- Added an explicit `TWITCH_FREEDOM_ALLOW_GPU=1` opt-in.
- Updated direct package constraints to the supplied July 2026 versions.
- Added package-resolution baseline verification.
- Added the PulseMesh adaptive scheduler and ordered BootPipeline.
- Moved AI batching and speech capture onto scheduler-managed recurrence.
- Added scheduler diagnostics to Control Center.
- Made raw chat render before encrypted persistence work.
- Added scheduler and Linux policy tests/scripts.
