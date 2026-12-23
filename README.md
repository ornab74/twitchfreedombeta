# Twitch Freedom Studio

A Flutter Twitch viewer and streaming-studio implementation with a local encrypted vault, grouped chat TTS, scene controls, and an optional Docker cloud relay. Gemma and its native inference dependencies have been removed.

This branch is a substantial studio implementation, **not a finished OBS replacement**. The capability table below is part of the product contract: controls must not claim a device is live without observed encoder/output progress.

## What is implemented

| Area | Current behavior |
|---|---|
| Viewing | Existing Twitch video/audio playback, saved channels, discovery and authenticated chat remain. |
| Chat display | Native text rendering; card, compact and overlay layouts; opt-in allowlisted Twitch emotes with bounded fetch/cache budgets. No chat HTML executes. |
| Voice | Installed system TTS voices, language/rate/pitch/volume, preview, queue bounds, expiry, duplicate handling and interruption recovery. Linux uses an owned eSpeak NG process. |
| Message grouping | Consecutive messages from the same channel/user are grouped on a configurable 0–5 second quiet timer; username is read once. A hard wait and message/text bounds prevent indefinite batching. |
| Speaking gate | Explicit session microphone capture pauses chat TTS for acoustic activity and resumes after a quiet interval. Samples remain local. This is an energy/zero-crossing heuristic, not a trained human-speech classifier. |
| Studio | Viewing/streaming switch, scene library, layout previews, text/chat/status overlays, battery state, elapsed time and observed sending/live status. |
| Local outputs | Desktop FFmpeg camera/microphone publishing to at most **two** configured RTMP(S) destinations. RTMPS is the default; plain RTMP requires explicit opt-in. |
| Cloud sources | Authenticated MPEG-TS-over-WebSocket ingest, up to **five** sources per studio, per-device expiring tokens, stream-scoped roles and encrypted destination settings. |
| Cloud outputs | Separate FFmpeg compositor and output workers, single/split/grid/PiP scenes, up to **ten** configured outputs. Twitch, YouTube, TikTok, LinkedIn and Facebook labels use the provider's supplied ingest URL/key; they do not confer platform access. |
| Selfie inset | Cloud PiP with position/size controls and optional green/blue-screen chroma key on a second source. |
| Remote controls | Private device pairing, then encrypted Twitch chat commands from a paired current broadcaster/moderator; immutable IDs, scope, freshness and durable replay counters checked per command. |
| Local monitoring | Silence/clipping/mute observations and bounded optional FFmpeg audio normalization. Timestamp-drift policy is implemented but needs independent audio/video timestamp telemetry to become a measured signal. |
| Cloudflare Clef | Explicit-consent, bounded audio/video sample analysis using Clef-omni. Validated advisory probabilities; model output does not execute commands. |
| Deployment | Single-instance and split control/media EC2 Docker Compose configurations; optional cloudflared required-post-quantum tunnel; mutual TLS for the split media connection. |

## Platform and feature boundaries

- **Linux, Windows and macOS:** FFmpeg-based desktop capture/output code is provided. Install a compatible system FFmpeg and select valid camera/microphone devices. macOS sandboxed distribution may require a signed native capture/encoder integration; do not assume an external executable works in every App Store package.
- **Android and iOS:** native camera preview/front-back switching, viewing, speech and cloud/remote management are implemented. **Mobile broadcasting is deliberately disabled until a native hardware encoder/transport adapter is integrated and device-tested.** The standard Flutter camera preview plugin is not a portable RTMP or MPEG-TS encoder.
- **Two cameras on one phone:** simultaneous front/rear capture is not implemented by this camera adapter. Rear/selfie PiP currently requires separate cloud sources. Automatic person segmentation without a controlled-color background is also not implemented.
- **Overlays:** app previews and desktop text overlays are implemented. Arbitrary browser overlays, cloud overlay burn-in, animated transitions and OBS plugin compatibility are not.
- **Chat providers:** live Twitch chat is connected. YouTube/TikTok/LinkedIn/Facebook chat adapters and their OAuth/application approvals are **not implemented**; multistream output support does not imply chat integration.
- **Cloud monitoring:** Clef analyzes a selected clip. There is no automatic continuous stream sampling or model-based millisecond lip-sync correction.
- **Security:** the project uses established libraries and conservative defaults, but it is not a security certification. Native media decoders, host security, account permissions and dependency maintenance remain part of the deployment boundary.

## Build and run

The project targets Flutter 3.44.0 / Dart 3.12 or compatible newer SDKs. Local Media Kit patches in `third_party/` preserve Linux rendering and shutdown behavior.

```bash
./scripts/install-linux-build-deps.sh
./tool/bootstrap.sh
flutter run --release -d linux
```

The bootstrap script generates Android, iOS, macOS, Windows and Linux platform projects and applies camera/microphone permissions, Apple usage descriptions and existing Linux policy. Build workflows already cover these platforms. Distribution signing and hardware acceptance are separate steps.

Linux speech uses `espeak-ng`; the microphone gate and FFmpeg capture use the installed Linux audio stack. Install enhanced OS voices in device settings for supported platform TTS engines. Voice quality and network/offline behavior of installed voices depend on the OS engine.

## First session

1. Create or unlock the encrypted workspace. Existing saved streams and preferences migrate without activating any removed AI feature.
2. Add a Twitch channel. For chat, authorize your Twitch application in **Control Center**.
3. Choose a chat layout, and explicitly enable emotes if wanted.
4. Open **Control Center → Chat voice and speech gate**, choose a voice, configure grouping, and apply voice settings. If the activity gate is enabled, start its microphone for the session.
5. Select **Streaming mode**. Choose local or cloud topology and configure destinations. Stream keys and cloud credentials are stored inside encrypted vault records.
6. On a desktop, select capture devices and start publishing. Camera permission alone does not start a stream.
7. For a crew, deploy the optional server, register sources and select a cloud scene. Use **Remote control** for separately paired Twitch control devices.

## Cloud deployment

Start with [the cloud deployment guide](docs/cloud-studio.md). It covers Docker, EC2, secrets, single/two-node deployment, transport protocol, authenticated URLs, role boundaries and operational limitations.

- [Cloudflare Clef monitoring](docs/clef-monitoring.md)
- [Paired Twitch control](docs/remote-control.md)
- [Speech behavior and grouping](docs/speech.md)
- [Platform capabilities](docs/studio-platforms.md)
- [28 feature ideas and working names](docs/product-roadmap.md)

A public hostname such as `https://studio.example.com` routes through cloudflared. A source receives a scoped `wss://studio.example.com/stream/<studio>/<device>` address and supplies its token in an Authorization header. Do not put credentials in URLs or Twitch chat.

The post-quantum tunnel setting applies to the cloudflared-to-Cloudflare hop. It does not prove post-quantum encryption across device TLS, internal traffic, provider RTMPS and every other hop.

## Verification

See [the validation report](docs/validation.md) for checks actually run and
hardware/deployment acceptance that remains.

The final local run passed **76 Flutter tests** and **24 cloud tests**. Static
analysis has no errors or warnings; informational style suggestions remain.
Real synthetic-media FFmpeg checks passed. Native app packages and Docker images
still need their build workflows and platform/deployment acceptance.

```bash
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze --no-fatal-infos
flutter test
./tool/verify_linux_ready.sh
dart run tool/security_check.dart
python3 -m pip install -r cloud/requirements.txt
cd cloud
python3 -m unittest discover -s tests -v
```

Cloud tests exercise authorization/stream boundaries, expiry/revocation, encrypted persistence, request/queue limits, media status, composition argument handling, real synthetic-media FFmpeg composition and the mocked Clef API contract. They do not publish to a live social-platform account.

The local vault encrypts **records** using AES-256-GCM; SQLite pages themselves are not encrypted, so file size, logical record categories and timing remain visible. See [SECURITY.md](SECURITY.md) for the implementation boundaries and [licensing](docs/licensing.md) before distributing FFmpeg or native voice/model components.
