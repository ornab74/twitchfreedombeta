import 'dart:async';
import 'dart:collection';

import 'speech_settings.dart';

/// Implementations must finish stop() after output has actually stopped.
/// speak() may remain pending after stop(); the queue handles that case.
abstract interface class SpeechOutput {
  Future<void> configure(SpeechSettings settings);
  Future<List<SpeechVoice>> voices();
  Future<void> speak(String text);
  Future<void> stop();
  Future<void> close();
}

final class SpeechQueueSnapshot {
  const SpeechQueueSnapshot({
    required this.speaking,
    required this.waitingForQuiet,
    required this.queuedCount,
    required this.droppedCount,
    required this.error,
  });
  final bool speaking;
  final bool waitingForQuiet;
  final int queuedCount;
  final int droppedCount;
  final String error;
}

final class _SpeechItem {
  _SpeechItem(this.id, this.createdAt, this.chunks);
  final String id;
  final DateTime createdAt;
  final List<String> chunks;
  int chunk = 0;
}

/// Bounded, FIFO, interruptible chat speech. Only the current short chunk is
/// repeated after interruption: no reliance on inconsistent platform pause APIs.
final class TtsQueue {
  TtsQueue({required this._output, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SpeechOutput _output;
  final DateTime Function() _clock;
  final Queue<_SpeechItem> _pending = Queue<_SpeechItem>();
  final LinkedHashSet<String> _seen = LinkedHashSet<String>();
  final StreamController<SpeechQueueSnapshot> _updates =
      StreamController<SpeechQueueSnapshot>.broadcast(sync: true);
  SpeechSettings _settings = const SpeechSettings();
  _SpeechItem? _current;
  Completer<void>? _interrupt;
  Future<void> _stopping = Future<void>.value();
  Future<void> _configuration = Future<void>.value();
  Timer? _quietTimer;
  bool _closed = false;
  bool _running = false;
  bool _speaking = false;
  bool _activity = false;
  bool _quiet = true;
  bool _monitorReady = false;
  bool _configuring = false;
  int _generation = 0;
  int _configurationGeneration = 0;
  int _dropped = 0;
  String _error = '';

  Stream<SpeechQueueSnapshot> get updates => _updates.stream;
  SpeechSettings get settings => _settings;
  SpeechQueueSnapshot get snapshot => SpeechQueueSnapshot(
    speaking: _speaking,
    waitingForQuiet: _settings.pauseForSpeech && (!_quiet || !_monitorReady),
    queuedCount: _pending.length + (_current == null ? 0 : 1),
    droppedCount: _dropped,
    error: _error,
  );

  bool get _canSpeak =>
      !_closed &&
      !_configuring &&
      _settings.enabled &&
      (!_settings.pauseForSpeech || (_monitorReady && _quiet && !_activity));

  Future<void> configure(SpeechSettings value) {
    if (_closed) return Future<void>.value();
    final configuration = ++_configurationGeneration;
    _configuring = true;
    final gateNeedsQuiet = value.pauseForSpeech && !_quiet;
    _settings = value.copyWith();
    _quietTimer?.cancel();
    _activity = value.pauseForSpeech && _activity;
    _quiet = !gateNeedsQuiet;
    if (gateNeedsQuiet && !_activity) {
      _quietTimer = Timer(
        Duration(milliseconds: _settings.quietMilliseconds),
        () {
          if (_closed || _activity) return;
          _quiet = true;
          _emit();
          _pump();
        },
      );
    }
    clear();
    _configuration = _configuration.catchError((Object _) {}).then((_) async {
      await _stopping;
      if (_closed || configuration != _configurationGeneration) return;
      try {
        if (_settings.enabled) {
          await _output
              .configure(_settings)
              .timeout(const Duration(seconds: 10));
          _error = '';
        } else if (!value.enabled) {
          _error = '';
        }
      } catch (_) {
        _settings = _settings.copyWith(enabled: false);
        _error =
            'Voice engine unavailable. Install a local system voice and retry.';
      } finally {
        if (configuration == _configurationGeneration) {
          _configuring = false;
          _emit();
          _pump();
        }
      }
    });
    return _configuration;
  }

  bool enqueue({
    required String id,
    required String text,
    DateTime? createdAt,
  }) {
    if (_closed || !_settings.enabled || id.isEmpty || _seen.contains(id)) {
      return false;
    }
    final clean = speechText(text);
    if (clean.isEmpty || clean.startsWith('!tf1')) return false;
    final when = createdAt ?? _clock();
    if (_clock().difference(when).inSeconds > _settings.maxAgeSeconds ||
        when.isAfter(_clock().add(const Duration(seconds: 30)))) {
      return false;
    }
    _seen.add(id);
    while (_seen.length > 512) {
      _seen.remove(_seen.first);
    }
    _expire();
    // Include the speaking item in the hard bound. Never evict it mid-sentence.
    if (_pending.length + (_current == null ? 0 : 1) >= _settings.maxQueue) {
      if (_pending.isEmpty) {
        _dropped++;
        _emit();
        return false;
      }
      _pending.removeFirst();
      _dropped++;
    }
    _pending.addLast(_SpeechItem(id, when, _chunks(clean)));
    _emit();
    _pump();
    return true;
  }

  void setMonitorReady(bool value) {
    _monitorReady = value;
    if (!value) {
      _quietTimer?.cancel();
      _activity = false;
      _quiet = true;
      if (_settings.pauseForSpeech) _stopActive();
    }
    _emit();
    _pump();
  }

  /// Accepts a detector's speech/activity decision, never raw chat commands.
  void setActivity(bool active) {
    if (_closed || !_settings.pauseForSpeech) return;
    if (active) {
      _quietTimer?.cancel();
      _activity = true;
      _quiet = false;
      if (_speaking) _stopActive();
    } else if (_activity) {
      _activity = false;
      _quietTimer?.cancel();
      _quietTimer = Timer(
        Duration(milliseconds: _settings.quietMilliseconds),
        () {
          if (_closed || _activity) return;
          _quiet = true;
          _emit();
          _pump();
        },
      );
    }
    _emit();
  }

  /// Clears queued text and interrupts playback. Monitoring remains armed.
  void clear() {
    _pending.clear();
    _current = null;
    _seen.clear();
    _stopActive();
    _emit();
  }

  void _stopActive() {
    _generation++;
    final interrupt = _interrupt;
    if (interrupt != null && !interrupt.isCompleted) interrupt.complete();
    _stopping = _stopping.then((_) async {
      try {
        await _output.stop().timeout(const Duration(seconds: 3));
      } catch (_) {
        // Fail closed: an unresponsive engine must not overlap the next item.
        _settings = _settings.copyWith(enabled: false);
        _error = 'Voice engine did not stop. Speech is disabled.';
        _emit();
      }
    });
  }

  void _expire() {
    final cutoff = _clock().subtract(
      Duration(seconds: _settings.maxAgeSeconds),
    );
    final expired = _pending
        .where((item) => item.createdAt.isBefore(cutoff))
        .length;
    _pending.removeWhere((item) => item.createdAt.isBefore(cutoff));
    _dropped += expired;
    if (!_speaking &&
        _current != null &&
        _current!.createdAt.isBefore(cutoff)) {
      _current = null;
      _dropped++;
    }
  }

  void _pump() {
    if (_running || !_canSpeak) return;
    _running = true;
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      await _stopping;
      while (_canSpeak) {
        _expire();
        if (_current == null) {
          if (_pending.isEmpty) break;
          _current = _pending.removeFirst();
        }
        final item = _current!;
        final generation = _generation;
        final cancel = Completer<void>();
        _interrupt = cancel;
        _speaking = true;
        _emit();
        try {
          await Future.any<void>(<Future<void>>[
            _output
                .speak(item.chunks[item.chunk])
                .timeout(const Duration(seconds: 45)),
            cancel.future,
          ]);
          if (generation == _generation && identical(item, _current)) {
            item.chunk++;
            if (item.chunk >= item.chunks.length) _current = null;
          }
        } catch (_) {
          if (generation == _generation) {
            _current = null;
            _error = 'Voice output failed. Check the selected system voice.';
            _stopActive();
          }
        } finally {
          _speaking = false;
          _interrupt = null;
          _emit();
        }
        await _stopping;
      }
    } finally {
      _running = false;
      _emit();
      if (_canSpeak && (_current != null || _pending.isNotEmpty)) {
        scheduleMicrotask(_pump);
      }
    }
  }

  void _emit() {
    if (!_updates.isClosed) _updates.add(snapshot);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _quietTimer?.cancel();
    clear();
    await _configuration;
    await _stopping;
    try {
      await _output.close().timeout(const Duration(seconds: 3));
    } catch (_) {
      // Output was already stopped above; disposal is best effort.
    } finally {
      await _updates.close();
    }
  }
}

/// Native text synthesis only: no HTML, SSML, URLs, formatting controls or
/// unbounded user input enters a voice engine. Rendering is handled separately.
String speechText(String text) {
  final bounded = String.fromCharCodes(text.runes.take(600));
  return bounded
      .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), 'link')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(
        RegExp('[\\x00-\\x1f\\x7f\\u202a-\\u202e\\u2066-\\u2069]'),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

List<String> _chunks(String text) {
  final result = <String>[];
  var remaining = text;
  while (remaining.length > 160) {
    var end = remaining.lastIndexOf(RegExp(r'[.!? ]'), 159);
    if (end < 50) end = 159;
    // Avoid bisecting a UTF-16 surrogate pair when there are no spaces.
    if (end > 0 &&
        remaining.codeUnitAt(end) >= 0xD800 &&
        remaining.codeUnitAt(end) <= 0xDBFF) {
      end--;
    }
    result.add(remaining.substring(0, end + 1).trim());
    remaining = remaining.substring(end + 1).trimLeft();
  }
  if (remaining.isNotEmpty) result.add(remaining);
  return result;
}
