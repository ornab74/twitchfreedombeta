import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/studio/studio_health.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1);
  StudioTelemetry sample(
    int seconds, {
    double rms = -80,
    double peak = -70,
    bool muted = false,
  }) => StudioTelemetry(
    at: start.add(Duration(seconds: seconds)),
    rmsDb: rms,
    peakDb: peak,
    muted: muted,
  );
  test('silence has hysteresis and never causes automatic amplification', () {
    final monitor = StudioHealthMonitor();
    var state = monitor.observe(sample(0), gainDb: 0, autoGainEnabled: true);
    expect(state.issues, isEmpty);
    state = monitor.observe(sample(4), gainDb: 0, autoGainEnabled: true);
    expect(state.issues, isEmpty);
    state = monitor.observe(sample(5), gainDb: 0, autoGainEnabled: true);
    expect(state.issues, contains(StudioHealthIssue.silent));
    expect(state.recommendedGainDb, isNull);
  });
  test('mute suppresses silence and gain advice', () {
    final monitor = StudioHealthMonitor();
    monitor.observe(sample(0), gainDb: 0, autoGainEnabled: true);
    final state = monitor.observe(
      sample(10, muted: true),
      gainDb: 0,
      autoGainEnabled: true,
    );
    expect(state.issues, <StudioHealthIssue>[StudioHealthIssue.muted]);
    expect(state.recommendedGainDb, isNull);
  });
  test('clipping needs three observations and gain is bounded', () {
    final monitor = StudioHealthMonitor();
    for (var i = 0; i < 2; i++) {
      expect(
        monitor
            .observe(
              sample(i, rms: -2, peak: 0),
              gainDb: -30,
              autoGainEnabled: true,
            )
            .issues,
        isNot(contains(StudioHealthIssue.clipping)),
      );
    }
    final state = monitor.observe(
      sample(2, rms: -2, peak: 0),
      gainDb: -30,
      autoGainEnabled: true,
    );
    expect(state.issues, contains(StudioHealthIssue.clipping));
    expect(state.recommendedGainDb, -30);
  });
  test('timestamp drift is flagged only when both media clocks exist', () {
    final monitor = StudioHealthMonitor();
    final state = monitor.observe(
      StudioTelemetry(
        at: start,
        rmsDb: -18,
        peakDb: -8,
        audioPts: const Duration(milliseconds: 1350),
        videoPts: const Duration(milliseconds: 1000),
      ),
      gainDb: 0,
      autoGainEnabled: false,
    );
    expect(state.driftMs, 350);
    expect(state.issues, contains(StudioHealthIssue.timestampDrift));
    expect(state.recommendedGainDb, isNull);
  });
}
