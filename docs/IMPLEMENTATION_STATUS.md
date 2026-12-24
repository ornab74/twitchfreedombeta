# Studio implementation status

See the current capability matrix in [README](../README.md), [platform guide](studio-platforms.md), and [cloud guide](cloud-studio.md). These replace the previous Gemma-era feature claims.

Implemented source areas: Gemma removal; grouped local TTS; microphone activity gating; Twitch chat layouts/emotes; scene/settings/overlay interfaces; desktop capture/local dual output; bounded cloud ingest and composition; cloud multistream outputs; encrypted paired Twitch controls; Clef sample analysis; single/split EC2 Docker deployment.

Release blockers: native Android/iOS broadcast encoder; same-phone simultaneous front/rear capture; automatic portrait segmentation; non-Twitch chat provider integrations; arbitrary cloud overlay burn-in; hardware/device acceptance; real provider accounts and ingest verification; signed platform artifacts; container deployment and release security/dependency review. No live services have been provisioned by the source implementation.
