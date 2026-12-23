# Studio validation

Validation date: December 23, 2026. This report covers the 0.3 source change in a
Linux development environment using Flutter 3.44.0 and Dart 3.12.0.

## Completed checks

- The resolved dependency baseline matches all 142 packages in the regenerated
  lockfile; Gemma plugins are absent.
- Whole-project Dart/Flutter analysis has no errors or warnings. Informational style
  suggestions remain, including in existing code; CI uses `--no-fatal-infos`.
- The final full Flutter unit/widget suite passed **76 tests**, including compact
  studio navigation, voice preferences, account replacement, durable control
  revocation and first-frame removal of private modal routes on lock.
- The cloud suite passed **24 tests**, including scoped authorization, encrypted
  persistence, actual FFmpeg composition, Clef's mocked API contract, consent,
  exact 4 MiB upload limits and authorization before upload buffering.
- Speech tests cover quiet timers, interruption, queue limits, cancellation,
  expiry, microphone opt-in, legacy settings and same-user message grouping.
- Chat tests cover plain-text rendering input, Unicode emote ranges and malformed
  metadata. Remote-control tests cover valid commands, roles, scope, freshness
  and persisted counters using the production protocol implementation.
- Studio tests cover destination limits, credentials in the encrypted model,
  layout bounds, health hysteresis, muted-audio behavior and explicit Clef consent.
- Real FFmpeg synthetic-media tests exercise desktop H.264/AAC MPEG-TS encoding,
  literal text overlays, normalization and cloud layouts/output lifecycle.
- Linux renderer checks, dependency checks, source checks and `git diff --check`
  pass. Compose files parse as YAML.

The development harness explicitly sets `CI=true`. This is Flutter's supported
way to identify an automated environment and skips its optional cloud-host
metadata detector. Package/artifact downloads retained TLS certificate
verification; the SQLite native asset hook also verified its published checksum.

## Acceptance still required

No live Twitch messages or real provider broadcasts were sent during validation.
Cloudflare Clef calls use a mocked response in tests. No AWS resources were
created, and the Docker images were not built or deployed in this environment.
Docker is not installed. Native desktop builds also could not run: the container
lacks Clang/CMake/Ninja and the GTK, MPV, libsecret and jsoncpp development
packages. The repository's build workflows install the required native tools;
their results must be checked separately from these unit tests.

Physical-device testing is required for camera/microphone coexistence, voice
engines, audio routing, battery reporting, app backgrounding and reconnects.
Windows/macOS desktop capture, signed platform packages, real service-provider
ingest and deployed five-source capacity are not proven by Linux unit tests.

Native mobile encoding, same-phone multicamera, automatic person segmentation,
non-Twitch chat providers and continuous Clef monitoring remain implementation
work, not merely unrun tests. See [the capability matrix](../README.md).
