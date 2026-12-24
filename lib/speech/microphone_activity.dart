import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:record/record.dart';

/// Pluggable activity source. A future audited speech classifier can implement
/// this interface without changing queue or UI behavior.
abstract interface class MicrophoneActivitySource {
  Future<void> start({
    required void Function(bool) onActivity,
    required void Function() onFailure,
  });
  Future<void> stop();
  Future<void> close();
}

/// Low-cost microphone activity gate, NOT a trained human-speech classifier.
/// RMS, zero-crossing and adaptive noise-floor checks reject silence and some
/// stationary noise, but music and loudspeaker TTS can still trigger it. Use
/// headphones for dependable talk-over behavior. No samples leave this process.
final class PcmActivityDetector {
  PcmActivityDetector({required this.onActivity});
  final void Function(bool) onActivity;
  final List<int> _frame = <int>[];
  double _noise = 0.003;
  int _positive = 0;
  int _negative = 0;
  bool _active = false;
  int? _lowByte;

  bool get active => _active;

  void add(Uint8List bytes) {
    for (final byte in bytes) {
      if (_lowByte == null) {
        _lowByte = byte;
        continue;
      }
      var sample = _lowByte! | (byte << 8);
      _lowByte = null;
      if (sample >= 32768) sample -= 65536;
      _frame.add(sample);
      if (_frame.length == 320) {
        _evaluate();
        _frame.clear();
      }
    }
  }

  void _evaluate() {
    var power = 0.0;
    var crossings = 0;
    for (var i = 0; i < _frame.length; i++) {
      final value = _frame[i] / 32768;
      power += value * value;
      if (i > 0 && (_frame[i] >= 0) != (_frame[i - 1] >= 0)) crossings++;
    }
    final rms = math.sqrt(power / _frame.length);
    final zcr = crossings / _frame.length;
    final candidate =
        rms > math.max(0.01, _noise * 2.8) && zcr >= 0.015 && zcr <= 0.35;
    if (!candidate && !_active) {
      _noise = (_noise * 0.98 + rms * 0.02).clamp(0.001, 0.04).toDouble();
    }
    if (candidate) {
      _positive++;
      _negative = 0;
      if (!_active && _positive >= 3) {
        _active = true;
        onActivity(true);
      }
    } else {
      _positive = 0;
      _negative++;
      if (_active && _negative >= 10) {
        _active = false;
        onActivity(false);
      }
    }
  }
}

final class LocalMicrophoneActivity implements MicrophoneActivitySource {
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _subscription;
  bool _closed = false;
  int _generation = 0;

  @override
  Future<void> start({
    required void Function(bool) onActivity,
    required void Function() onFailure,
  }) async {
    if (_closed) throw StateError('Microphone monitor closed');
    await stop();
    final generation = _generation;
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) {
      throw StateError('Microphone permission denied');
    }
    if (generation != _generation || _closed) return;
    final stream = await recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: false,
      ),
    );
    if (generation != _generation || _closed) {
      await recorder.stop();
      return;
    }
    final detector = PcmActivityDetector(onActivity: onActivity);
    _subscription = stream.listen(
      (chunk) {
        if (generation == _generation && !_closed) detector.add(chunk);
      },
      onError: (Object _) {
        if (generation == _generation && !_closed) onFailure();
      },
      onDone: () {
        if (generation == _generation && !_closed) onFailure();
      },
    );
  }

  @override
  Future<void> stop() async {
    _generation++;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    if (_recorder != null) await _recorder!.stop();
  }

  @override
  Future<void> close() async {
    _closed = true;
    await stop();
    await _recorder?.dispose();
    _recorder = null;
  }
}
