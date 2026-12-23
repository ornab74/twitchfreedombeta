# PulseMesh adaptive task scheduler

PulseMesh is the application's central asynchronous work coordinator. It is not
a thread pool or a native media encoder. It
organizes Dart futures into resource-aware lanes while preserving Flutter's
single UI isolate.

## Lanes

| Lane | Typical work | Concurrency |
|---|---|---:|
| realtime | chat keepalive, immediate state transitions | 4 |
| interactive | user-triggered actions | 2 |
| network | Twitch API and resolver work | 3 |
| ai | Reserved legacy capability; no Gemma work is registered | 1 |
| maintenance | Periodic maintenance | 1 |

The global cap is four running tasks. The generic `modelReady`/`requiresModel`
capability remains in the scheduler API for compatibility; the application sets
it false. It neither loads a model nor starts inference. Explicit Clef requests
use the optional cloud API. Camera, FFmpeg and speech own their lifecycles.

## New scheduling ideas

### Resource-credit surface

Every task declares an estimated cost. Credits regenerate more slowly while
video is active, which naturally yields capacity to playback and chat. Realtime
work can bypass low credits; AI and maintenance work cannot.

### Affinity gravity

Tasks can declare an affinity such as `audio:<channel>`. A small score boost keeps
related work adjacent without allowing affinity to defeat deadlines.

### Deadline curvature and fairness aging

Queued work gains priority with age. Deadlines create a nonlinear priority
boost as they approach, so old low-priority tasks cannot starve and urgent
interactive work still wins.

### Epoch-scoped cancellation

Scopes use monotonically increasing epochs. Switching channels or locking the
vault increments the scope epoch. Already-running work detects that its epoch
is stale even after the scope is immediately reused, avoiding the common race
where a Boolean cancellation flag gets cleared too early.

### Single-flight coalescing

Equivalent tasks share one future. Multiple UI rebuilds or repeated taps cannot
start duplicate network requests when they use the
same task key.

### Adaptive recurrence

Recurring scheduler tasks have bounded adaptive intervals and cancellation.
The speech queue has separate bounded timers for grouping and quiet intervals.
It does not wait for an LLM review or a periodic transcription job.

### Capability gates

Tasks can require an unlocked vault or another capability. They stay queued instead
of repeatedly failing while the capability is unavailable.

### Bounded recovery

Retry policies use bounded exponential backoff plus jitter. Retry state remains
inside the scheduler, not scattered across UI widgets.

## Clean boot order

The `BootPipeline` runs these explicit stages:

1. Platform rendering/security policy
2. PulseMesh startup
3. Vault existence and secure-store probe
4. Optional remembered unlock
5. Encrypted state hydration
6. Ready state and recurring-task arming

There are no model downloads or model-attestation boot stages.

A required stage fails closed. Optional future stages can be marked nonfatal.
