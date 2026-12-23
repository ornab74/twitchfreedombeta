import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import 'chat_speech_batcher.dart';
import 'microphone_activity.dart';
import 'speech_settings.dart';
import 'system_speech_output.dart';
import 'tts_queue.dart';

export 'speech_settings.dart';

/// Session-scoped microphone capture and local speech output. Merely creating
/// this service or restoring preferences never requests microphone permission.
final class ChatSpeechService extends ChangeNotifier {
  ChatSpeechService({
    SpeechOutput? output,
    MicrophoneActivitySource? microphone,
  }) {
    _output = output ?? SystemSpeechOutput();
    _microphone = microphone ?? LocalMicrophoneActivity();
    _queue = TtsQueue(output: _output);
    _batcher = ChatSpeechBatcher(
      onBatch: (batch) => _queue.enqueue(
        id: batch.id,
        text: batch.text,
        createdAt: batch.createdAt,
      ),
      onChanged: () {
        if (!_disposed) notifyListeners();
      },
    );
    _subscription = _queue.updates.listen((_) {
      if (!_disposed) notifyListeners();
    });
  }

  late final SpeechOutput _output;
  late final MicrophoneActivitySource _microphone;
  late final TtsQueue _queue;
  late final ChatSpeechBatcher _batcher;
  late final StreamSubscription<SpeechQueueSnapshot> _subscription;
  List<SpeechVoice> _voices = const <SpeechVoice>[];
  bool _listening = false;
  bool _disposed = false;
  Future<void>? _closing;
  bool _startingMicrophone = false;
  int _microphoneGeneration = 0;
  Future<void> _microphoneOperation = Future<void>.value();
  String _microphoneError = '';

  SpeechSettings get settings => _queue.settings;
  bool get enabled => settings.enabled;
  bool get speaking => _queue.snapshot.speaking;
  bool get waitingForQuiet => _queue.snapshot.waitingForQuiet;
  int get queuedCount =>
      _queue.snapshot.queuedCount + (_batcher.hasPending ? 1 : 0);
  int get groupingMessages => _batcher.pendingMessages;
  int get droppedCount => _queue.snapshot.droppedCount;
  bool get listening => _listening;
  bool get startingMicrophone => _startingMicrophone;
  List<SpeechVoice> get voices => List<SpeechVoice>.unmodifiable(_voices);
  String get status {
    if (_microphoneError.isNotEmpty) return _microphoneError;
    if (_queue.snapshot.error.isNotEmpty) return _queue.snapshot.error;
    if (!enabled) return 'Chat speech off';
    if (settings.pauseForSpeech && !_listening) {
      return 'Start the microphone gate to read chat';
    }
    if (waitingForQuiet) return 'Waiting for microphone quiet';
    if (speaking) return 'Reading chat';
    if (_batcher.hasPending) {
      return 'Grouping ${_batcher.pendingMessages} chat messages';
    }
    return 'Ready • $queuedCount queued';
  }

  Future<void> configure(SpeechSettings value) async {
    if (_disposed) return;
    if (!value.enabled || !value.pauseForSpeech) await setListening(false);
    _batcher.configure(value);
    await _queue.configure(value);
    _batcher.configure(_queue.settings);
    _queue.setMonitorReady(_listening);
  }

  Future<void> refreshVoices() async {
    try {
      _voices = await _output.voices();
    } catch (_) {
      _voices = const <SpeechVoice>[];
    }
    if (!_disposed) notifyListeners();
  }

  void enqueue(ChatMessage message) {
    if (!enabled ||
        message.isOwn ||
        message.text.trimLeft().startsWith('!tf1')) {
      return;
    }
    _batcher.add(
      id: message.id,
      channel: message.channel,
      userId: message.tags['user-id'] ?? message.user.toLowerCase(),
      username: message.user,
      text: message.text,
      createdAt: message.timestamp,
    );
  }

  void previewVoice() {
    _queue.enqueue(
      id: 'voice-preview-${DateTime.now().microsecondsSinceEpoch}',
      text:
          'Your chat voice is ready. Messages wait while the microphone is active.',
    );
  }

  void clear() {
    _batcher.clear();
    _queue.clear();
  }

  /// Capture starts only through an explicit user action, never preference load.
  Future<void> setListening(bool value) {
    final generation = ++_microphoneGeneration;
    if (!value) {
      _listening = false;
      _queue.setMonitorReady(false);
    }
    _microphoneOperation = _microphoneOperation.catchError((Object _) {}).then((
      _,
    ) async {
      if (_disposed && value) return;
      if (!value) {
        try {
          await _microphone.stop().timeout(const Duration(seconds: 3));
          _microphoneError = '';
        } catch (_) {
          _microphoneError =
              'Microphone stopped delivering samples. Check the device before restarting.';
        }
        _startingMicrophone = false;
      } else if (generation == _microphoneGeneration) {
        _startingMicrophone = true;
        _microphoneError = '';
        if (!_disposed) notifyListeners();
        var sourceFailed = false;
        try {
          await _microphone.start(
            onActivity: (active) {
              if (generation == _microphoneGeneration && _listening) {
                _queue.setActivity(active);
              }
            },
            onFailure: () {
              if (generation != _microphoneGeneration || _disposed) return;
              sourceFailed = true;
              _listening = false;
              _queue.setMonitorReady(false);
              _microphoneError =
                  'Microphone gate interrupted. Chat speech is paused.';
              notifyListeners();
            },
          );
          if (generation == _microphoneGeneration &&
              !_disposed &&
              !sourceFailed) {
            _listening = true;
            _queue.setMonitorReady(true);
          } else {
            await _microphone.stop();
          }
        } catch (_) {
          _listening = false;
          _queue.setMonitorReady(false);
          _microphoneError =
              'Microphone unavailable. Check permission or the current capture device.';
        } finally {
          _startingMicrophone = false;
        }
      }
      if (!_disposed) notifyListeners();
    });
    return _microphoneOperation;
  }

  Future<void> suspend() async {
    _batcher.clear();
    await Future.wait<void>(<Future<void>>[
      _queue.configure(settings.copyWith(enabled: false)),
      setListening(false),
    ]);
  }

  Future<void> close() {
    dispose();
    return _closing ?? Future<void>.value();
  }

  Future<void> _closeResources() async {
    final speechClosed = _queue.close();
    try {
      await _microphoneOperation.timeout(const Duration(seconds: 5));
      await _microphone.close().timeout(const Duration(seconds: 3));
    } catch (_) {
      // The generation fence already discards every later microphone callback.
    } finally {
      await _subscription.cancel();
      await speechClosed;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _batcher.close();
    _microphoneGeneration++;
    super.dispose();
    _closing = _closeResources();
    unawaited(_closing!);
  }
}
