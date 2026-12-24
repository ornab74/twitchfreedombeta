# Security model

## Local data

The existing vault uses Argon2id (64 MiB, three iterations, parallelism two) to derive a password key. A random vault-unlock key wraps versioned data keys. Individual records use the maintained `cryptography` AES-256-GCM implementation with fresh nonces and associated data binding logical type, obscured identifier and key version. Logical identifiers use HMAC-SHA-256. Password changes rewrap the vault key; data-key rotation migrates records transactionally.

Stream keys, cloud credentials, paired-device keys, replay counters, preferences and chat history are encrypted records. SQLite is not page-encrypted: record categories, size, update timing and other filesystem metadata remain visible. The optional OS keyring stores a vault-unlock key, and password unlock continues to work if the keyring is unavailable.

Gemma, local LLM agents, model downloads and their native plugin dependencies have been removed. Existing obsolete encrypted records may remain in an old vault but are not loaded or used by the new runtime. Deleting obsolete records and model files should be a separate user-directed migration; do not silently delete a user's files.

## Capture, speech and rendering

The app requests camera/microphone access only for requested capture actions. The TTS microphone gate is session scoped, disabled by default, and uses local samples. Voice output uses installed OS engines; an installed voice can have its own network behavior. Linux uses an owned eSpeak NG process, with text supplied over stdin and no shell.

Chat renders as native Flutter text spans and validated Twitch emote IDs. There is no HTML/WebView interpretation of chat. Emote fetching has a fixed HTTPS CDN, no redirects, byte limits, concurrency limits and a bounded cache. Bidi/control characters are normalized. FFmpeg text overlays use files and disabled expansion so chat text is not interpreted as filter expressions.

Capture and output processes receive structured argument arrays. Destination credentials can still be visible to privileged local process inspection; a compromised host is outside this boundary. Stream keys must not be placed in logs, screenshots or public diagnostics.

## Paired Twitch control

See [remote-control.md](docs/remote-control.md). Remote reception starts disabled. Private out-of-band pairing is mandatory. Every live command checks a current broadcaster/moderator badge, immutable Twitch user/room IDs, channel and target scope, AES-GCM authentication, a short age window and a durable increasing sequence. A badge or display name alone is never authority. History and local echoes cannot execute commands.

The command schema contains only bounded scene/mute/gain/overlay/stop actions. No shell, arbitrary URL, credential or general configuration evaluator is exposed. Receiver persistence precedes action application, giving at-most-once semantics; delivery and application acknowledgements are not guaranteed by Twitch chat.

## Optional cloud boundary

Control, publisher and viewer tokens have explicit stream/device scopes and expiry. The owner bootstrap token is an administrative secret. Public media/control requests require credentials; credentials never appear in query strings. Destination hosts are operator-allowlisted and RTMPS certificate verification stays enabled. Plain RTMP is a separate explicit compatibility opt-in.

The gateway stores authenticated encrypted records. The media worker does not receive the database key or owner token. Containers use non-root identities, read-only roots, dropped capabilities, no-new-privileges and resource limits. The single-node deployment exposes no host ports and uses an outbound cloudflared connection. The two-node connection uses a private network and mutual TLS plus worker authentication. No Docker socket or cloud instance role is mounted into the media worker.

Cloudflare Tunnel's required post-quantum setting covers its tunnel connection. Cloudflare terminates edge TLS, and the compositor necessarily processes plaintext media. Do not claim end-to-end post-quantum encryption or zero-knowledge composition.

Clef is disabled unless the server configuration and the user's sample-upload consent both enable it. Its fixed typed questions return bounded advisory probabilities. Media remains request-scoped in application memory. Model output never grants permissions, unmutes audio, changes a scene or executes a command. See [clef-monitoring.md](docs/clef-monitoring.md).

## Limits and release requirements

This is an implementation, not a guarantee that every dependency or media decoder is free of defects. Review release image digests, transitive dependency locks and SBOMs; patch FFmpeg and native media libraries; verify provider permissions and deployment limits. Multi-process/distributed failover is not implemented. A compromised OS, keylogger, accessibility service, account or process with unlocked-memory access remains outside the protection offered by encrypted storage.

Use synthetic media and redacted diagnostics for reports. Never include live tokens, pairing material, stream keys, vault files, private media or chat history in public issue reports.
