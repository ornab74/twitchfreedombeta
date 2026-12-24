import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/speech/chat_speech_batcher.dart';
import 'package:twitch_freedom_ultra/speech/speech_settings.dart';

void main() {
  test(
    'adjacent same-user messages group after quiet time with username once',
    () {
      fakeAsync((time) {
        final batches = <SpeechBatch>[];
        final epoch = DateTime.utc(2026);
        final batcher =
            ChatSpeechBatcher(
              onBatch: batches.add,
              clock: () => epoch.add(time.elapsed),
            )..configure(
              const SpeechSettings(
                enabled: true,
                groupWindowMilliseconds: 2500,
              ),
            );
        batcher.add(
          id: '1',
          channel: 'room',
          userId: '42',
          username: 'Alice',
          text: 'Hello',
          createdAt: epoch,
        );
        time.elapse(const Duration(seconds: 1));
        batcher.add(
          id: '2',
          channel: 'room',
          userId: '42',
          username: 'Alice',
          text: 'How is it going?',
          createdAt: epoch.add(time.elapsed),
        );
        time.elapse(const Duration(milliseconds: 2499));
        expect(batches, isEmpty);
        time.elapse(const Duration(milliseconds: 1));
        expect(batches.single.text, 'Alice says: Hello. How is it going?');
        expect('Alice'.allMatches(batches.single.text).length, 1);
        expect(batcher.pendingMessages, 0);
        batcher.close();
      });
    },
  );

  test('different users and channels flush promptly without reordering', () {
    fakeAsync((time) {
      final batches = <SpeechBatch>[];
      final epoch = DateTime.utc(2026);
      final batcher = ChatSpeechBatcher(
        onBatch: batches.add,
        clock: () => epoch.add(time.elapsed),
      )..configure(const SpeechSettings(enabled: true));
      batcher.add(
        id: '1',
        channel: 'a',
        userId: '1',
        username: 'Alice',
        text: 'one',
        createdAt: epoch,
      );
      batcher.add(
        id: '2',
        channel: 'a',
        userId: '2',
        username: 'Bob',
        text: 'two',
        createdAt: epoch,
      );
      batcher.add(
        id: '3',
        channel: 'a',
        userId: '1',
        username: 'Alice',
        text: 'three',
        createdAt: epoch,
      );
      batcher.add(
        id: '4',
        channel: 'b',
        userId: '1',
        username: 'Alice',
        text: 'four',
        createdAt: epoch,
      );
      time.elapse(const Duration(milliseconds: 2500));
      expect(batches.map((b) => b.text), <String>[
        'Alice says: one',
        'Bob says: two',
        'Alice says: three',
        'Alice says: four',
      ]);
      batcher.close();
    });
  });

  test(
    'continuous same-user messages cannot extend a batch beyond five seconds',
    () {
      fakeAsync((time) {
        final batches = <SpeechBatch>[];
        final epoch = DateTime.utc(2026);
        final batcher = ChatSpeechBatcher(
          onBatch: batches.add,
          clock: () => epoch.add(time.elapsed),
        )..configure(const SpeechSettings(enabled: true));
        for (var i = 0; i < 5; i++) {
          batcher.add(
            id: '$i',
            channel: 'a',
            userId: '1',
            username: 'Alice',
            text: 'message $i',
            createdAt: epoch.add(time.elapsed),
          );
          time.elapse(const Duration(seconds: 1));
        }
        expect(batches.length, 1);
        expect(batches.single.text, contains('message 4'));
        expect(batcher.hasPending, isFalse);
        batcher.close();
      });
    },
  );

  test(
    'batch text is bounded, duplicate and control IDs are skipped, clear cancels timers',
    () {
      fakeAsync((time) {
        final batches = <SpeechBatch>[];
        final epoch = DateTime.utc(2026);
        final batcher = ChatSpeechBatcher(
          onBatch: batches.add,
          clock: () => epoch.add(time.elapsed),
        )..configure(const SpeechSettings(enabled: true));
        expect(
          batcher.add(
            id: 'one',
            channel: 'a',
            userId: '1',
            username: 'Alice',
            text: 'a' * 400,
            createdAt: epoch,
          ),
          isTrue,
        );
        expect(
          batcher.add(
            id: 'one',
            channel: 'a',
            userId: '1',
            username: 'Alice',
            text: 'duplicate',
            createdAt: epoch,
          ),
          isFalse,
        );
        expect(
          batcher.add(
            id: 'control',
            channel: 'a',
            userId: '1',
            username: 'Alice',
            text: '!tf1 envelope',
            createdAt: epoch,
          ),
          isFalse,
        );
        batcher.add(
          id: 'two',
          channel: 'a',
          userId: '1',
          username: 'Alice',
          text: 'b' * 400,
          createdAt: epoch,
        );
        expect(batches.length, 1);
        expect(batches.single.text.runes.length, lessThanOrEqualTo(600));
        batcher.clear();
        time.elapse(const Duration(seconds: 10));
        expect(batches.length, 1);
        batcher.configure(
          const SpeechSettings(
            enabled: true,
            groupWindowMilliseconds: 0,
            readUsernames: false,
          ),
        );
        batcher.add(
          id: 'three',
          channel: 'a',
          userId: '1',
          username: 'Alice',
          text: 'immediate',
          createdAt: epoch.add(time.elapsed),
        );
        expect(batches.last.text, 'immediate');
        batcher.close();
      });
    },
  );
}
