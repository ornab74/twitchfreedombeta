import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/control/secure_chat_control.dart';
import 'package:twitch_freedom_ultra/core/models.dart';

void main() {
  final now = DateTime.utc(2026, 12, 23, 12);
  final pair = ControlPair(
    id: 'bca86fb9-98e0-4974-a7b4-c992abf6a184',
    target: '76c06a2b-33ce-4ea2-9ddb-0993803955cf',
    channel: 'channel',
    roomId: '123',
    userId: '456',
    key: base64UrlEncode(List<int>.generate(32, (i) => i)),
    sent: 1,
  );
  ChatMessage message(
    String text, {
    String user = '456',
    String room = '123',
    String role = 'moderator/1',
  }) => ChatMessage(
    id: 'message',
    channel: 'channel',
    user: 'display-name',
    text: text,
    timestamp: now,
    tags: {'user-id': user, 'room-id': room, 'badges': role},
  );
  final codec = ControlCodec();

  test(
    'paired command interoperates within Twitch 500 character limit',
    () async {
      final text = await codec.encode(
        pair,
        ControlAction(StudioCommand.scene, 'main'),
        now,
      );
      expect(text.length, lessThanOrEqualTo(500));
      expect(text, isNot(contains('main')));
      final decoded = await codec.decode(pair, message(text), pair.target, now);
      expect(decoded?.action.command, StudioCommand.scene);
      expect(decoded?.action.value, 'main');
      expect(decoded?.sequence, 1);
    },
  );
  test(
    'account, channel room, target and current role must all match',
    () async {
      final text = await codec.encode(
        pair,
        ControlAction(StudioCommand.mute, true),
        now,
      );
      expect(
        await codec.decode(pair, message(text, user: '789'), pair.target, now),
        isNull,
      );
      expect(
        await codec.decode(pair, message(text, room: '789'), pair.target, now),
        isNull,
      );
      expect(
        await codec.decode(
          pair,
          message(text, role: 'subscriber/1'),
          pair.target,
          now,
        ),
        isNull,
      );
      expect(
        await codec.decode(pair, message(text), 'another-device', now),
        isNull,
      );
      expect(hasControlRole({'badges': 'notmoderator/1'}), isFalse);
    },
  );
  test(
    'received sequence prevents replay after serialization and reload',
    () async {
      final text = await codec.encode(
        pair,
        ControlAction(StudioCommand.mute, true),
        now,
      );
      final restored = ControlPair.fromJson(
        pair.counters(received: 1).toJson(),
      );
      expect(
        await codec.decode(restored, message(text), pair.target, now),
        isNull,
      );
    },
  );
  test('old and future commands expire', () async {
    final old = await codec.encode(
      pair,
      ControlAction(StudioCommand.stop, null),
      now.subtract(const Duration(seconds: 31)),
    );
    final future = await codec.encode(
      pair,
      ControlAction(StudioCommand.stop, null),
      now.add(const Duration(seconds: 6)),
    );
    expect(await codec.decode(pair, message(old), pair.target, now), isNull);
    expect(await codec.decode(pair, message(future), pair.target, now), isNull);
  });
  test(
    'invalid envelopes and values fail closed without executing actions',
    () async {
      expect(
        await codec.decode(
          pair,
          message('!tf1 ${pair.id} malformed'),
          pair.target,
          now,
        ),
        isNull,
      );
      expect(
        () => ControlAction(StudioCommand.gain, double.nan),
        throwsFormatException,
      );
      expect(() => ControlAction(StudioCommand.gain, 3), throwsFormatException);
      expect(
        () => ControlAction(StudioCommand.scene, 'https://example.com'),
        throwsFormatException,
      );
      expect(() => ControlPair.fromJson({'v': 1}), throwsFormatException);
    },
  );
}
