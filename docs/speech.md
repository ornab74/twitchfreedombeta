# Chat speech and microphone activity

The assistant runtime, model downloader, generated chat rewrites, and old model
onboarding have been removed. Existing vault records are still readable; legacy
assistant settings and generated chat metadata are ignored. No user model files
outside this repository are deleted by the upgrade.

## Use

1. Unlock the vault and open Settings.
2. Enable chat speech, load the installed voice list, and select a voice and locale.
3. Set speaking rate, pitch, volume, queue capacity, maximum message age, and the
   message grouping interval (default 2.5 seconds; zero disables grouping).
4. For talk-over behavior, enable the microphone gate, then explicitly start it.
   Capture does not start automatically on launch or after vault unlock.
5. Use headphones. A microphone facing the output loudspeaker can detect the
   app's own voice and interrupt it repeatedly.

Speech settings are encrypted in the existing record-level AES-GCM vault under
`speech_preferences/main`. The gate retains only a 20 ms processing frame plus
small detector state in memory. It does not save PCM, transcribe conversations,
or upload microphone data. Camera/stream broadcasting, when explicitly enabled
elsewhere, is a separate audio-capture path.

## Implemented behavior

- Android, iOS, macOS and Windows use installed system voices through
  [flutter_tts](https://pub.dev/packages/flutter_tts/versions/4.2.5). Enhanced
  voices must be installed in the operating system. Android voices explicitly
  marked `network_required` are omitted. The operating system and its installed
  engine govern voice quality and any unreported network behavior.
- Linux uses the installed `espeak-ng` executable as a basic offline fallback.
  Chat text is sent through stdin, never interpreted as shell code or SSML. The
  owned child process can be interrupted without cancelling other applications'
  accessibility speech. It is not a neural premium voice.
- [record](https://pub.dev/packages/record/versions/7.2.0) captures mono PCM16 at
  16 kHz, with echo cancellation/noise suppression requested where available.
- The local detector checks RMS energy, zero-crossing rate, and an adaptive noise
  floor. It is an **acoustic activity gate, not a trained human-speech classifier**.
  Music, noise and nearby speakers can trigger it. `MicrophoneActivitySource` is
  the integration boundary for a future audited, bundled speech classifier.
- Consecutive messages from the same account in the same channel are grouped
  until the inactivity timer expires. The username is read once for the group.
  A different user or channel flushes the preceding group immediately to preserve
  conversation order. Continuous messages cannot extend a group beyond five
  seconds; groups also stop at eight messages or 520 body characters.
- The FIFO is bounded (default 30, hard maximum 100), deduplicates message IDs,
  expires stale chat (default 90 seconds), and ignores `!tf1` control envelopes.
  Own messages are omitted to avoid local-echo repetition. Historic chat is not
  replayed after unlock.
- Long messages are bounded to 600 Unicode code points and split into short
  chunks. Detection immediately stops output. After an uninterrupted quiet
  interval (default 1.1 seconds), the current chunk restarts before later
  messages. A short phrase may repeat; this avoids relying on inconsistent
  pause/resume support in native engines.
- A missing, interrupted, or denied microphone blocks speech while the gate is
  enabled. A voice engine that cannot stop disables speech. Vault locking stops
  speech, clears queued text, and releases the microphone.

## Platform setup

Linux requires `espeak-ng`, `pulseaudio-utils` (`parecord`, `pactl`), and `ffmpeg`
with a working PulseAudio or PipeWire/PulseAudio service. The process is launched
without a shell. These tools are not installed automatically by the app.

Android requires `RECORD_AUDIO`, a runtime permission grant, and the TTS service
query documented by flutter_tts. iOS/macOS require a microphone usage description;
macOS also requires the audio-input entitlement. The generated-platform
configuration script supplies the app declarations. Real devices still need
route, echo-cancellation, interruption, and background-lifecycle testing.

The speech queue and activity gate have deterministic unit tests. Test coverage
of application logic does not replace native voice and microphone acceptance
testing. There is no neural VAD model or remote neural TTS service bundled in
this release.
