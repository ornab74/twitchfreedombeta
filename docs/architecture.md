# Architecture

The Flutter viewer and studio share an encrypted vault and Twitch account service. Gemma and LLM orchestration are removed. `lib/speech` owns installed voices, bounded/grouped message delivery and the session microphone activity gate. `lib/chat` parses trusted TLS IRC events and renders untrusted content through native text/emote fragments.

`lib/studio` separates scene/destination settings, local monitoring, camera preview, desktop FFmpeg publishing and the HTTPS cloud client. The viewer keeps its original playback engine. Studio settings do not themselves indicate a live connection: live/sending state follows observed output progress. Mobile camera preview is not treated as an encoder.

`lib/control` handles encrypted paired Twitch commands independently of visible chat and TTS. The receiver persists sequence state before invoking a closed command set on the studio controller. Vault lock tears down the home surface and its capture/control services.

The optional Python gateway owns device credentials, roles and encrypted configuration. A separate media worker receives bounded MPEG-TS chunks, composes sources, encodes a program and remuxes outputs. The gateway/media link is an internal network on one host or mutually authenticated TLS on two hosts. Cloudflared provides public HTTPS/WebSocket ingress with the requested post-quantum tunnel mode.

Clef is a separate explicitly enabled advisory request path. Live provider chat aggregation beyond Twitch and native mobile broadcasting are open integration work, not hidden behind mock adapters.
