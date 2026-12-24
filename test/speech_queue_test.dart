import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/speech/chat_speech_service.dart';
import 'package:twitch_freedom_ultra/speech/microphone_activity.dart';
import 'package:twitch_freedom_ultra/speech/tts_queue.dart';

final class FakeSpeechOutput implements SpeechOutput {
  final List<String> spoken = <String>[];
  final List<Completer<void>> completions = <Completer<void>>[];
  int stops = 0;
  bool failStop = false;
  @override
  Future<void> configure(SpeechSettings settings) async {}
  @override
  Future<List<SpeechVoice>> voices() async => const <SpeechVoice>[];
  @override
  Future<void> speak(String text) {
    spoken.add(text);
    final completion = Completer<void>();
    completions.add(completion);
    return completion.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (failStop) throw StateError('device unavailable');
    // Deliberately do not complete speak(): native plugins may behave this way.
  }

  @override
  Future<void> close() async {}
}

final class FakeMicrophone implements MicrophoneActivitySource {
  int starts = 0;
  int stops = 0;
  bool failImmediately = false;
  void Function(bool)? activity;
  @override
  Future<void> start({
    required void Function(bool) onActivity,
    required void Function() onFailure,
  }) async {
    starts++;
    activity = onActivity;
    if (failImmediately) onFailure();
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('interrupts promptly and waits for an uninterrupted quiet interval', () {
    fakeAsync((time) {
      final output = FakeSpeechOutput();
      final queue = TtsQueue(output: output);
      unawaited(
        queue.configure(
          const SpeechSettings(
            enabled: true,
            pauseForSpeech: true,
            quietMilliseconds: 600,
          ),
        ),
      );
      time.flushMicrotasks();
      queue.enqueue(id: 'one', text: 'First sentence.');
      time.flushMicrotasks();
      expect(output.spoken, isEmpty, reason: 'Gate must be started explicitly');
      queue.setMonitorReady(true);
      time.flushMicrotasks();
      expect(output.spoken, <String>['First sentence.']);
      queue.setActivity(true);
      time.flushMicrotasks();
      expect(queue.snapshot.speaking, isFalse);
      queue.setActivity(false);
      time.elapse(const Duration(milliseconds: 500));
      expect(output.spoken.length, 1);
      queue.setActivity(true);
      time.elapse(const Duration(seconds: 1));
      expect(output.spoken.length, 1);
      queue.setActivity(false);
      time.elapse(const Duration(milliseconds: 600));
      expect(output.spoken.length, 2);
      // A late completion from the interrupted native utterance cannot advance
      // or clear the restarted one.
      output.completions.first.complete();
      time.flushMicrotasks();
      expect(queue.snapshot.speaking, isTrue);
      output.completions.last.complete();
      time.flushMicrotasks();
      expect(queue.snapshot.queuedCount, 0);
      unawaited(queue.close());
      time.flushMicrotasks();
    });
  });

  test(
    'queue includes active item in its bound, deduplicates and expires stale chat',
    () {
      fakeAsync((time) {
        final output = FakeSpeechOutput();
        final epoch = DateTime.utc(2026);
        final queue = TtsQueue(
          output: output,
          clock: () => epoch.add(time.elapsed),
        );
        unawaited(
          queue.configure(
            const SpeechSettings(enabled: true, maxQueue: 2, maxAgeSeconds: 10),
          ),
        );
        time.flushMicrotasks();
        expect(queue.enqueue(id: 'one', text: 'First'), isTrue);
        time.flushMicrotasks();
        expect(queue.enqueue(id: 'one', text: 'Duplicate'), isFalse);
        queue.enqueue(id: 'two', text: 'Old queued');
        queue.enqueue(id: 'three', text: 'New queued');
        expect(queue.snapshot.queuedCount, 2);
        expect(queue.snapshot.droppedCount, 1);
        time.elapse(const Duration(seconds: 11));
        output.completions.first.complete();
        time.flushMicrotasks();
        expect(output.spoken, <String>['First']);
        expect(queue.snapshot.queuedCount, 0);
        expect(queue.snapshot.droppedCount, 2);
        unawaited(queue.close());
        time.flushMicrotasks();
      });
    },
  );

  test(
    'disabling or clearing prevents late native completion from reading queued messages',
    () {
      fakeAsync((time) {
        final output = FakeSpeechOutput();
        final queue = TtsQueue(output: output);
        unawaited(queue.configure(const SpeechSettings(enabled: true)));
        time.flushMicrotasks();
        queue.enqueue(id: 'one', text: 'First');
        queue.enqueue(id: 'two', text: 'Second');
        time.flushMicrotasks();
        unawaited(queue.configure(const SpeechSettings(enabled: false)));
        time.flushMicrotasks();
        output.completions.first.complete();
        time.flushMicrotasks();
        expect(output.spoken.length, 1);
        expect(queue.snapshot.queuedCount, 0);
        expect(queue.enqueue(id: 'three', text: 'Disabled'), isFalse);
        unawaited(queue.close());
        time.flushMicrotasks();
      });
    },
  );

  test('voice reconfiguration cannot clear an active microphone gate', () {
    fakeAsync((time) {
      final output = FakeSpeechOutput();
      final queue = TtsQueue(output: output);
      unawaited(
        queue.configure(
          const SpeechSettings(
            enabled: true,
            pauseForSpeech: true,
            quietMilliseconds: 300,
          ),
        ),
      );
      time.flushMicrotasks();
      queue.setMonitorReady(true);
      queue.setActivity(true);
      unawaited(
        queue.configure(
          const SpeechSettings(
            enabled: true,
            pauseForSpeech: true,
            quietMilliseconds: 300,
            pitch: 1.2,
          ),
        ),
      );
      time.flushMicrotasks();
      queue.enqueue(id: 'one', text: 'Wait for the speaker');
      time.flushMicrotasks();
      expect(output.spoken, isEmpty);
      queue.setActivity(false);
      time.elapse(const Duration(milliseconds: 300));
      expect(output.spoken, <String>['Wait for the speaker']);
      unawaited(queue.close());
      time.flushMicrotasks();
    });
  });

  test('stop failures disable output before another item starts', () {
    fakeAsync((time) {
      final output = FakeSpeechOutput();
      final queue = TtsQueue(output: output);
      unawaited(queue.configure(const SpeechSettings(enabled: true)));
      time.flushMicrotasks();
      queue.enqueue(id: 'one', text: 'First');
      time.flushMicrotasks();
      output.failStop = true;
      queue.clear();
      time.flushMicrotasks();
      expect(queue.settings.enabled, isFalse);
      expect(queue.snapshot.error, isNotEmpty);
      expect(queue.enqueue(id: 'two', text: 'Second'), isFalse);
      unawaited(queue.close());
      time.flushMicrotasks();
    });
  });

  test('speech serialization bounds and rejects control envelopes', () {
    fakeAsync((time) {
      final output = FakeSpeechOutput();
      final queue = TtsQueue(output: output);
      unawaited(queue.configure(const SpeechSettings(enabled: true)));
      time.flushMicrotasks();
      expect(
        queue.enqueue(id: 'control', text: '!tf1 encrypted-control'),
        isFalse,
      );
      expect(
        speechText('<speak>Hello</speak>\nhttps://example.com/path\u202e'),
        'Hello link',
      );
      expect(speechText('a' * 2000).length, 600);
      unawaited(queue.close());
      time.flushMicrotasks();
    });
  });

  test(
    'restoring enabled speech does not automatically start microphone capture',
    () {
      fakeAsync((time) {
        final mic = FakeMicrophone();
        final service = ChatSpeechService(
          output: FakeSpeechOutput(),
          microphone: mic,
        );
        unawaited(
          service.configure(
            const SpeechSettings(enabled: true, pauseForSpeech: true),
          ),
        );
        time.flushMicrotasks();
        expect(mic.starts, 0);
        expect(service.listening, isFalse);
        expect(service.waitingForQuiet, isTrue);
        unawaited(service.setListening(true));
        time.flushMicrotasks();
        expect(mic.starts, 1);
        expect(service.listening, isTrue);
        unawaited(service.suspend());
        time.flushMicrotasks();
        expect(service.listening, isFalse);
        expect(service.enabled, isFalse);
        unawaited(service.close());
        time.flushMicrotasks();
      });
    },
  );

  test('a microphone that fails during startup stays blocked', () {
    fakeAsync((time) {
      final mic = FakeMicrophone()..failImmediately = true;
      final service = ChatSpeechService(
        output: FakeSpeechOutput(),
        microphone: mic,
      );
      unawaited(
        service.configure(
          const SpeechSettings(enabled: true, pauseForSpeech: true),
        ),
      );
      time.flushMicrotasks();
      unawaited(service.setListening(true));
      time.flushMicrotasks();
      expect(service.listening, isFalse);
      expect(service.waitingForQuiet, isTrue);
      expect(service.status, contains('interrupted'));
      unawaited(service.close());
      time.flushMicrotasks();
    });
  });

  test(
    'PCM activity detection handles odd chunk boundaries and releases on silence',
    () {
      final events = <bool>[];
      final detector = PcmActivityDetector(onActivity: events.add);
      final bytes = ByteData(320 * 2 * 4);
      for (var i = 0; i < bytes.lengthInBytes ~/ 2; i++) {
        bytes.setInt16(
          i * 2,
          (math.sin(i * 2 * math.pi * 500 / 16000) * 6000).round(),
          Endian.little,
        );
      }
      final data = bytes.buffer.asUint8List();
      detector.add(data.sublist(0, 101));
      detector.add(data.sublist(101));
      expect(events, <bool>[true]);
      detector.add(Uint8List(320 * 2 * 10));
      expect(events, <bool>[true, false]);
    },
  );

  test('voice settings reject non-finite and out-of-range values', () {
    final value = SpeechSettings.fromJson(<String, Object?>{
      'rate': double.nan,
      'pitch': 99,
      'volume': -1,
      'maxQueue': 10000,
      'quietMilliseconds': 0,
      'language': 'en\ncommand',
    });
    expect(value.rate, 0.5);
    expect(value.pitch, 2);
    expect(value.volume, 0);
    expect(value.maxQueue, 100);
    expect(value.quietMilliseconds, 300);
    expect(value.language, 'en-US');
  });
}
