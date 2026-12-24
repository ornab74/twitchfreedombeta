# Studio capabilities and device validation

This implementation separates a **viewing workspace**, a **streaming workspace**,
and two broadcast topologies. The Flutter UI is shared across operating systems;
media capture and publishing capabilities remain explicit.

## Implemented paths

| Capability | Android / iOS | Linux | macOS | Windows |
| --- | --- | --- | --- | --- |
| Studio scenes, destination settings, encrypted persistence | Implemented | Implemented | Implemented | Implemented |
| Front / rear camera preview | Official `camera` adapter | Not supplied | Not supplied | Not supplied |
| Battery / charging status | `battery_plus` | `battery_plus` | `battery_plus` | `battery_plus` |
| Local camera + microphone RTMPS publish | Native encoder still needed | FFmpeg V4L2 + PulseAudio | FFmpeg AVFoundation | FFmpeg DirectShow |
| Two local output destinations | Native encoder still needed | Implemented argument pipeline | Implemented argument pipeline | Implemented argument pipeline |
| Secure cloud management and Clef clip review | Implemented | Implemented | Implemented | Implemented |
| MPEG-TS feed over authenticated WSS | Native encoder still needed | FFmpeg transport | FFmpeg transport | FFmpeg transport |
| Simultaneous front/rear cameras on one phone | Native multi-camera adapter still needed | N/A | N/A | N/A |
| Automatic person segmentation | Model adapter still needed | Model adapter still needed | Model adapter still needed | Model adapter still needed |

These are implementation capabilities, not claims of device certification. In
this editing environment the pure Dart core and actual FFmpeg filter/encoding
path were exercised with synthetic video/audio. Physical camera, microphone,
platform signing, hardware encoders, thermal behavior, and live provider ingest
still need target-device testing. Build the generated platform folders with the
repository bootstrap scripts before packaging.

The official [camera package](https://pub.dev/packages/camera) supports Android,
iOS, and web. This native application deliberately does not substitute a fake
desktop camera implementation. [battery_plus](https://pub.dev/packages/battery_plus)
provides battery APIs across the requested operating systems; machines without
battery telemetry show unavailable rather than a synthetic percentage.

## Local solo / dual streaming

1. Unlock the encrypted vault and enter the Studio workspace.
2. Select **Outputs → Solo / dual** and add at most two destinations. Supply the
   provider-issued server URL and stream key separately. RTMPS is the default;
   plaintext RTMP requires an explicit setting and is labelled accordingly.
3. Set a capture device under **Settings**. Linux uses `/dev/videoN` and the
   system's default PulseAudio microphone. macOS uses numeric AVFoundation
   device indices. Windows uses the exact DirectShow camera and microphone
   names. FFmpeg must be installed on PATH with the necessary capture drivers,
   `libx264`, AAC, `drawtext`, `dynaudnorm`, `astats`, and `alimiter` filters.
4. Choose Single or Portrait and start the broadcast. Multi-feed layouts require
   the cloud compositor. Selecting Split/Grid/PiP in local mode is a layout
   draft; starting it fails with a capability explanation.

Both local outputs are mapped explicitly from the same capture in one FFmpeg
process. There is no shell expansion or arbitrary command field. Each output
has its own encoder mapping, so two destinations can require substantially more
CPU than one. Destination stream keys appear in local FFmpeg process arguments; an administrator or another process running as the same OS user can inspect them. Vault encryption does not hide credentials from the trusted publishing process. The app displays **OUTPUT SENDING** only after encoder progress.
It does not claim the platform has made the channel publicly live.

Manual local audio gain, mute, and scene changes restart the encoder. This is a
visible reconnect, not a seamless production switch. Failed connections stop;
there is no infinite retry loop or unbounded recording backlog.

## Cloud orchestra and secondary controllers

See [cloud-studio.md](cloud-studio.md) for server provisioning, authorization,
allowlisted destinations, deployment topology, and Cloudflare Tunnel limits.

The app's **Connect / register device** form accepts an HTTPS origin. An owner
can create a stream and register a publisher, obtaining a one-hour device token
and an authenticated WSS ingest path. A second device with a scoped controller
token can connect to an existing stream with publisher registration switched
off. Controller authorization is enforced on the server, independently of UI
controls. Tokens are stored in the encrypted vault, sent in Authorization
headers, and omitted from URLs and FFmpeg arguments.

Registration creates a new device record. It does not silently rotate or revoke
existing publisher credentials; owners must revoke unused devices through the
server API when replacing them. The server allows five registered publishers.

Each desktop publisher sends H.264/AAC MPEG-TS in binary WebSocket frames of at
most 64 KiB. It waits for the corresponding server ACK before reading the next
frame from FFmpeg's stdout. There is at most one application frame in flight.
An ACK timeout stops ingest. The ACK means acceptance into a bounded queue; it
does not mean a viewer has received the frame. The cloud **LIVE** indicator
uses the server's media output progress, independently of feed connectivity.

Choose sources in Stream management and use **Start cloud output** to compose
already-publishing feeds. The first selected feed supplies program audio. Cloud
program mute changes the compositor output; it does not stop microphone capture
on source devices. Source-level recording permission remains a separate concern.

## Rear camera with a selfie cutout

The PiP scene treats the first source as the main/rear view and the second as the
selfie inset. Normalized horizontal position, vertical position, width, and
height keep the inset within the canvas. The controls provide an accurate layout
preview even when remote video previews are unavailable.

Cloud mode implements **green-screen chroma key** on the second source, preserving
transparency when composited over the first source. The default key color is
`#00FF00`; the server schema also supports a bounded similarity parameter. The
app's toggle accurately says “Remove green background.” This requires a physical
green backdrop; it is not an automatic person-segmentation model.

A second device can provide the selfie feed using an actual supported encoder.
Capturing front and rear cameras concurrently on one phone requires a native
AVFoundation multi-cam / Android concurrent-camera adapter and device capability
checks. The ordinary camera preview adapter switches lenses; it does not pretend
to capture both. No segmentation model is downloaded or executed implicitly.

## Overlays, chat, and resource limits

Scenes retain up to eight text, title, chat, or live-status layers. Flutter
previews render native widgets without HTML. Desktop publishing burns layers
into the output using FFmpeg `drawtext` with **textfile inputs and expansion
explicitly disabled**. Chat strings cannot become FFmpeg filter expressions.

Chat overlays keep the latest three messages and at most 400 Unicode code points.
Updates are debounced and written by atomic textfile replacement; FFmpeg reloads
the text without restarting the encoder. Scratch overlay files are plaintext
because FFmpeg must render them. Unix scratch directories are restricted to the
current user and removed on stop; an OS crash can leave scratch files behind.
Do not treat output overlays as secret storage.

Latency presets bound capture queues and configure encoder bitrate/buffer
budgets. Ultra live uses smaller queues and higher bitrate. It can increase CPU,
heat, power use, and sensitivity to network stalls. The budgets are policy
settings, not promises of end-to-end delivery latency or a measured total process
memory cap. The desktop process and OS codec buffers have their own allocations.

## Audio health and Cloudflare Clef

Local monitoring is opt-in and uses FFmpeg audio metadata. It detects sustained
silence, near-clipping peaks, and explicit mute. `StudioHealthMonitor` also
accepts separate audio/video timestamps and labels their divergence as
**timestamp drift**. The current desktop capture adapter does not supply those
independent timestamps, so it does not claim automatic lip-sync measurement.

Optional dynamic normalization is implemented in FFmpeg, with a maximum 2×
amplification, a silence/noise threshold, and a peak limiter. It runs on the
captured source, adds buffering, and is not driven by a general-purpose LLM.

**Health → Cloudflare Clef review** uploads a user-selected MP4, WebM, WAV, or MP3
clip of at most 4 MiB only after explicit consent for that upload. The app sends
raw bytes to its authenticated server endpoint, not the Cloudflare API token.
The server owns Cloudflare credentials, request quotas, and model invocation.
The returned scores are displayed as advisory similarity scores, not confirmed
faults, precise lip-sync delay, or permission to alter a broadcast. No automatic
continuous stream extraction is represented as implemented.

## Functional checks

The repository includes `studio_policy_test.dart` and `studio_health_test.dart`
for local output limits, transport/origin checks, credential redaction, literal
overlay behavior, bounded PiP placement, explicit Clef consent, silence
hysteresis, clipping persistence, and timestamp labeling. Two studio widget tests
also exercise desktop, phone, landscape, and transient window sizes, settings
navigation, and return to viewing mode without accessing capture devices.
Run them with:

```sh
flutter test test/studio_policy_test.dart test/studio_health_test.dart test/studio_ui_test.dart
# Separate synthetic codec check: no cameras, microphones, or network calls.
dart test/studio_encoder_smoke.dart
```

Before releasing to a platform, validate a real device's camera/microphone
permission flow, capture device enumeration, stopping during connection setup,
network interruption, cloud token expiry, and both output destinations using
accounts and test streams the owner has authorized.
