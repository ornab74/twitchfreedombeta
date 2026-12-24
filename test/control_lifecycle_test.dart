import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/chat/irc_client.dart';
import 'package:twitch_freedom_ultra/control/secure_chat_control.dart';
import 'package:twitch_freedom_ultra/core/models.dart';

final class MemoryControlStore implements ControlPairStore {
  final records = <String, Map<String, Object?>>{};
  bool unlocked = true;
  int identityWrites = 0;
  Future<void> Function(String, Map<String, Object?>)? beforeWrite;
  @override
  bool get isUnlocked => unlocked;
  @override
  Future<Map<String, Object?>?> getJson(String type, String id) async =>
      records['$type/$id'];
  @override
  Future<List<Map<String, Object?>>> getAllJson(String type) async => records
      .entries
      .where((entry) => entry.key.startsWith('$type/'))
      .map((entry) => Map<String, Object?>.of(entry.value))
      .toList();
  @override
  Future<void> putJson(
    String type,
    String id,
    Map<String, Object?> value,
  ) async {
    if (!unlocked) throw StateError('Locked');
    await beforeWrite?.call(type, value);
    if (type == 'remote_control') identityWrites++;
    records['$type/$id'] = Map<String, Object?>.of(value);
  }

  @override
  Future<void> delete(String type, String id) async {
    if (!unlocked) throw StateError('Locked');
    records.remove('$type/$id');
  }
}

void main() {
  late MemoryControlStore store;
  late StreamController<ChatEvent> events;
  late SecureChatControl remote;
  late List<ControlAction> applied;
  const userId = '456';

  setUp(() {
    store = MemoryControlStore();
    events = StreamController<ChatEvent>.broadcast();
    applied = <ControlAction>[];
    remote = SecureChatControl.withStore(
      store: store,
      events: events.stream,
      apply: (action) async => applied.add(action),
    );
  });
  tearDown(() async {
    remote.dispose();
    await events.close();
  });

  Future<String> pairing() =>
      remote.createPairing(channel: 'channel', roomId: '123', userId: userId);

  ChatMessage message(String text) => ChatMessage(
    id: 'test-message',
    channel: 'channel',
    user: 'display-name',
    text: text,
    timestamp: DateTime.now(),
    tags: {'user-id': userId, 'room-id': '123', 'badges': 'moderator/1'},
  );

  test('concurrent initialization is idempotent and starts disabled', () async {
    await Future.wait([remote.initialize(), remote.initialize()]);
    expect(store.identityWrites, 1);
    expect(remote.enabled, isFalse);
    expect(remote.deviceId, isNotEmpty);
  });

  test(
    'concurrent preparation persists strictly increasing counters',
    () async {
      await remote.initialize();
      await pairing();
      final pair = remote.pairs.single;
      final envelopes = await Future.wait(
        List.generate(
          3,
          (_) => remote.prepare(
            pair.id,
            ControlAction(StudioCommand.mute, true),
            userId,
          ),
        ),
      );
      final decoded = <int>[];
      for (final envelope in envelopes) {
        final command = await ControlCodec().decode(
          pair,
          message(envelope),
          pair.target,
          DateTime.now(),
        );
        decoded.add(command!.sequence);
      }
      expect(decoded, [1, 2, 3]);
      expect(store.records['control_pair/${pair.id}']!['sent'], 3);
    },
  );

  test(
    'revoke during a counter write survives reload and old pairing import',
    () async {
      await remote.initialize();
      final export = await pairing();
      final pair = remote.pairs.single;
      final entered = Completer<void>();
      final release = Completer<void>();
      store.beforeWrite = (type, value) async {
        if (type == 'control_pair' && value['sent'] == 1) {
          entered.complete();
          await release.future;
        }
      };
      final pending = remote.prepare(
        pair.id,
        ControlAction(StudioCommand.mute, true),
        userId,
      );
      final rejected = expectLater(pending, throwsStateError);
      await entered.future;
      final revocation = remote.revoke(pair.id);
      release.complete();
      await rejected;
      await revocation;
      expect(
        store.records.containsKey('control_revocation/${pair.id}'),
        isTrue,
      );
      expect(store.records.containsKey('control_pair/${pair.id}'), isFalse);
      remote.dispose();
      remote = SecureChatControl.withStore(
        store: store,
        events: events.stream,
        apply: (action) async => applied.add(action),
      );
      await remote.initialize();
      expect(remote.pairs, isEmpty);
      await expectLater(remote.importPairing(export), throwsStateError);
    },
  );

  test(
    'turning reception off cancels an in-flight action even after re-enable',
    () async {
      await remote.initialize();
      await pairing();
      final pair = remote.pairs.single;
      final entered = Completer<void>();
      final release = Completer<void>();
      var blocked = false;
      store.beforeWrite = (type, value) async {
        if (type == 'control_pair' && value['received'] == 1 && !blocked) {
          blocked = true;
          entered.complete();
          await release.future;
        }
      };
      remote.setEnabled(true);
      final envelope = await ControlCodec().encode(
        pair.counters(sent: 1),
        ControlAction(StudioCommand.mute, true),
        DateTime.now(),
      );
      events.add(ChatMessageReceived(message(envelope)));
      await entered.future.timeout(const Duration(seconds: 3));
      remote.setEnabled(false);
      remote.setEnabled(true);
      release.complete();
      // An outgoing preparation joins the same queue and observes the saved
      // receive counter without applying the cancelled incoming command.
      await remote.prepare(
        pair.id,
        ControlAction(StudioCommand.stop, null),
        userId,
      );
      expect(applied, isEmpty);
      expect(store.records['control_pair/${pair.id}']!['received'], 1);
    },
  );

  test(
    'a persisted revocation also excludes a leftover pairing record',
    () async {
      await remote.initialize();
      final export = await pairing();
      final data = Map<String, Object?>.from(jsonDecode(export) as Map);
      final id = data['id']! as String;
      store.records['control_revocation/$id'] = {'id': id};
      remote.dispose();
      remote = SecureChatControl.withStore(
        store: store,
        events: events.stream,
        apply: (action) async => applied.add(action),
      );
      await remote.initialize();
      expect(remote.pairs, isEmpty);
    },
  );
}
