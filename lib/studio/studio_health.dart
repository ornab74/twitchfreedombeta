/// Local signal checks; timestamp drift is not semantic lip-sync detection.
final class StudioTelemetry {
  const StudioTelemetry({
    required this.at,
    required this.rmsDb,
    required this.peakDb,
    this.audioPts,
    this.videoPts,
    this.droppedFrames = 0,
    this.muted = false,
  });
  final DateTime at;
  final double rmsDb;
  final double peakDb;
  final Duration? audioPts;
  final Duration? videoPts;
  final int droppedFrames;
  final bool muted;
}

enum StudioHealthIssue {
  muted,
  silent,
  clipping,
  timestampDrift,
  droppedFrames,
}

final class StudioHealthSnapshot {
  const StudioHealthSnapshot({
    this.issues = const <StudioHealthIssue>[],
    this.recommendedGainDb,
    this.rmsDb = -90,
    this.peakDb = -90,
    this.driftMs,
  });
  final List<StudioHealthIssue> issues;
  final double? recommendedGainDb;
  final double rmsDb;
  final double peakDb;
  final int? driftMs;
}

final class StudioHealthMonitor {
  DateTime? _silentSince;
  DateTime? _lastObservation;
  DateTime? _lastGainDecision;
  int _clippingWindows = 0;
  StudioHealthSnapshot observe(
    StudioTelemetry sample, {
    required double gainDb,
    required bool autoGainEnabled,
  }) {
    if (_lastObservation != null && !sample.at.isAfter(_lastObservation!)) {
      return StudioHealthSnapshot(
        rmsDb: _validDb(sample.rmsDb),
        peakDb: _validDb(sample.peakDb),
      );
    }
    _lastObservation = sample.at;
    final rms = _validDb(sample.rmsDb);
    final peak = _validDb(sample.peakDb);
    final issues = <StudioHealthIssue>[];
    if (sample.muted) issues.add(StudioHealthIssue.muted);
    if (!sample.muted && rms < -55) {
      _silentSince ??= sample.at;
      if (sample.at.difference(_silentSince!) >= const Duration(seconds: 5)) {
        issues.add(StudioHealthIssue.silent);
      }
    } else {
      _silentSince = null;
    }
    _clippingWindows = peak >= -0.5 ? _clippingWindows + 1 : 0;
    if (_clippingWindows >= 3) issues.add(StudioHealthIssue.clipping);
    final drift = sample.audioPts == null || sample.videoPts == null
        ? null
        : (sample.audioPts! - sample.videoPts!).inMilliseconds;
    if (drift != null && drift.abs() > 150) {
      issues.add(StudioHealthIssue.timestampDrift);
    }
    if (sample.droppedFrames > 5) issues.add(StudioHealthIssue.droppedFrames);
    double? recommendation;
    final cooldownReady =
        _lastGainDecision == null ||
        sample.at.difference(_lastGainDecision!) >= const Duration(seconds: 2);
    if (autoGainEnabled && !sample.muted && cooldownReady) {
      if (issues.contains(StudioHealthIssue.clipping)) {
        recommendation = (gainDb - 1).clamp(-30, 6).toDouble();
      } else if (rms > -45 && rms < -25 && peak < -8) {
        recommendation = (gainDb + 0.5).clamp(-30, 6).toDouble();
      }
      if (recommendation != null) _lastGainDecision = sample.at;
    }
    return StudioHealthSnapshot(
      issues: List<StudioHealthIssue>.unmodifiable(issues),
      recommendedGainDb: recommendation,
      rmsDb: rms,
      peakDb: peak,
      driftMs: drift,
    );
  }

  void reset() {
    _silentSince = null;
    _lastObservation = null;
    _lastGainDecision = null;
    _clippingWindows = 0;
  }

  double _validDb(double value) =>
      value.isFinite ? value.clamp(-120, 6).toDouble() : -120;
}
