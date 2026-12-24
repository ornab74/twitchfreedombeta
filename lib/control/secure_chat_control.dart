import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../chat/irc_client.dart';
import '../core/models.dart';
import '../security/vault.dart';

enum StudioCommand { scene, mute, gain, overlay, stop }

/// Closed command schema: no URLs, credentials, scripts or arbitrary settings.
final class ControlAction {
  ControlAction(this.command, this.value) {
    final valid = switch (command) {
      StudioCommand.scene =>
        value is String &&
            RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(value as String),
      StudioCommand.mute || StudioCommand.overlay => value is bool,
      StudioCommand.gain =>
        value is num &&
            (value as num).isFinite &&
            (value as num) >= 0 &&
            (value as num) <= 2,
      StudioCommand.stop => value == null,
    };
    if (!valid) throw const FormatException('Invalid control action.');
  }
  final StudioCommand command;
  final Object? value;
}

final class ControlPair {
  const ControlPair({
    required this.id,
    required this.target,
    required this.channel,
    required this.roomId,
    required this.userId,
    required this.key,
    this.sent = 0,
    this.received = 0,
  });
  final String id, target, channel, roomId, userId, key;
  final int sent, received;
  Map<String, Object?> toJson({bool includeCounters = true}) => {
    'v': 1,
    'id': id,
    'target': target,
    'channel': channel,
    'roomId': roomId,
    'userId': userId,
    'key': key,
    if (includeCounters) 'sent': sent,
    if (includeCounters) 'received': received,
  };
  static ControlPair fromJson(Map<String, Object?> json) {
    const uuidPattern = r'^[a-f0-9-]{36}$';
    if (json['v'] != 1 ||
        !RegExp(uuidPattern).hasMatch(json['id'] as String? ?? '') ||
        !RegExp(uuidPattern).hasMatch(json['target'] as String? ?? '') ||
        !RegExp(
          r'^[a-z0-9_]{3,25}$',
        ).hasMatch(json['channel'] as String? ?? '') ||
        !RegExp(r'^\d{1,20}$').hasMatch(json['roomId'] as String? ?? '') ||
        !RegExp(r'^\d{1,20}$').hasMatch(json['userId'] as String? ?? '') ||
        base64Url.decode(json['key'] as String? ?? '').length != 32) {
      throw const FormatException('Invalid pairing record.');
    }
    final sent = json['sent'] as int? ?? 0;
    final received = json['received'] as int? ?? 0;
    if (sent < 0 || received < 0)
      throw const FormatException('Invalid sequence.');
    return ControlPair(
      id: json['id']! as String,
      target: json['target']! as String,
      channel: json['channel']! as String,
      roomId: json['roomId']! as String,
      userId: json['userId']! as String,
      key: json['key']! as String,
      sent: sent,
      received: received,
    );
  }

  ControlPair counters({int? sent, int? received}) => ControlPair(
    id: id,
    target: target,
    channel: channel,
    roomId: roomId,
    userId: userId,
    key: key,
    sent: sent ?? this.sent,
    received: received ?? this.received,
  );
}

final class VerifiedControl {
  const VerifiedControl(this.action, this.sequence);
  final ControlAction action;
  final int sequence;
}

/// Established AES-256-GCM library; Twitch carries only encrypted commands.
final class ControlCodec {
  final AesGcm _aes = AesGcm.with256bits();
  static const prefix = '!tf1 ';
  static final _aad = utf8.encode('twitch-freedom:control:v1');
  Future<String> encode(
    ControlPair pair,
    ControlAction action,
    DateTime now,
  ) async {
    final json = <String, Object?>{
      's': pair.channel,
      't': pair.target,
      'r': pair.roomId,
      'u': pair.userId,
      'n': pair.sent,
      'i': now.toUtc().millisecondsSinceEpoch ~/ 1000,
      'c': action.command.name,
      'a': action.value,
    };
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(json)),
      secretKey: SecretKey(base64Url.decode(pair.key)),
      aad: _aad,
    );
    final encoded = '$prefix${pair.id} ${base64UrlEncode(box.concatenation())}';
    if (encoded.runes.length > 500)
      throw const FormatException('Control exceeds Twitch message limit.');
    return encoded;
  }

  Future<VerifiedControl?> decode(
    ControlPair pair,
    ChatMessage message,
    String target,
    DateTime now,
  ) async {
    // Only invoke on live TLS IRC events, never history or local echo.
    if (message.channel != pair.channel ||
        target != pair.target ||
        message.tags['room-id'] != pair.roomId ||
        message.tags['user-id'] != pair.userId ||
        !hasControlRole(message.tags) ||
        message.text.length > 500)
      return null;
    final parts = message.text.split(' ');
    if (parts.length != 3 || parts[0] != '!tf1' || parts[1] != pair.id)
      return null;
    try {
      final packed = base64Url.decode(parts[2]);
      if (packed.length < 29 || packed.length > 350) return null;
      final bytes = await _aes.decrypt(
        SecretBox.fromConcatenation(packed, nonceLength: 12, macLength: 16),
        secretKey: SecretKey(base64Url.decode(pair.key)),
        aad: _aad,
      );
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      if (json.length != 8 ||
          json['s'] != pair.channel ||
          json['t'] != target ||
          json['r'] != pair.roomId ||
          json['u'] != pair.userId ||
          json['n'] is! int ||
          json['i'] is! int)
        return null;
      final sequence = json['n'] as int;
      if (sequence <= pair.received || sequence <= 0) return null;
      final age =
          now.toUtc().millisecondsSinceEpoch ~/ 1000 - (json['i'] as int);
      if (age > 30 || age < -5) return null;
      return VerifiedControl(
        ControlAction(
          StudioCommand.values.byName(json['c'] as String),
          json['a'],
        ),
        sequence,
      );
    } catch (_) {
      return null;
    }
  }
}

bool hasControlRole(Map<String, String> tags) {
  final badges = (tags['badges'] ?? '').split(',').toSet();
  return badges.contains('broadcaster/1') || badges.contains('moderator/1');
}

/// Minimal persistence contract keeps control lifecycle testable without a
/// platform keyring. The production adapter always uses the encrypted vault.
abstract interface class ControlPairStore {
  bool get isUnlocked;
  Future<Map<String, Object?>?> getJson(String type, String id);
  Future<List<Map<String, Object?>>> getAllJson(String type);
  Future<void> putJson(String type, String id, Map<String, Object?> value);
  Future<void> delete(String type, String id);
}

final class _VaultControlPairStore implements ControlPairStore {
  _VaultControlPairStore(this.vault);
  final VaultRepository vault;
  @override
  bool get isUnlocked => vault.isUnlocked;
  @override
  Future<Map<String, Object?>?> getJson(String type, String id) =>
      vault.getJson(type, id);
  @override
  Future<List<Map<String, Object?>>> getAllJson(String type) =>
      vault.getAllJson(type);
  @override
  Future<void> putJson(String type, String id, Map<String, Object?> value) =>
      vault.putJson(type, id, value);
  @override
  Future<void> delete(String type, String id) => vault.delete(type, id);
}

/// Serialized durable counters give at-most-once execution, including restart.
/// Remote reception is always disabled at launch and on vault lock.
final class SecureChatControl extends ChangeNotifier {
  SecureChatControl({
    required VaultRepository vault,
    required Stream<ChatEvent> events,
    required Future<void> Function(ControlAction) apply,
  }) : this.withStore(
         store: _VaultControlPairStore(vault),
         events: events,
         apply: apply,
       );

  @visibleForTesting
  SecureChatControl.withStore({
    required ControlPairStore store,
    required this.events,
    required this.apply,
  }) : _store = store;

  final ControlPairStore _store;
  final Stream<ChatEvent> events;
  final Future<void> Function(ControlAction) apply;
  final ControlCodec _codec = ControlCodec();
  final Map<String, ControlPair> _pairs = {};
  final Set<String> _revoked = {};
  StreamSubscription<ChatEvent>? _subscription;
  Future<void> _work = Future<void>.value();
  Future<void>? _initialization;
  String deviceId = '';
  String status = 'Remote control is off';
  bool enabled = false;
  bool _disposed = false;
  bool _initialized = false;
  int _receptionEpoch = 0;
  int _pending = 0;
  DateTime? _lastAccepted;
  List<ControlPair> get pairs => List.unmodifiable(_pairs.values);
  bool get _available => !_disposed && _store.isUnlocked;

  Future<void> initialize() {
    if (!_available || _initialized) return Future<void>.value();
    return _initialization ??= _initialize().whenComplete(() {
      _initialization = null;
    });
  }

  Future<void> _initialize() async {
    final identity = await _store.getJson('remote_control', 'identity');
    if (!_available) return;
    final storedId = identity?['deviceId'];
    deviceId =
        storedId is String && RegExp(r'^[a-f0-9-]{36}$').hasMatch(storedId)
        ? storedId
        : const Uuid().v4();
    await _store.putJson('remote_control', 'identity', {'deviceId': deviceId});
    if (!_available) return;
    final tombstones = await _store.getAllJson('control_revocation');
    if (!_available) return;
    for (final entry in tombstones) {
      final id = entry['id'];
      if (id is String) _revoked.add(id);
    }
    final records = await _store.getAllJson('control_pair');
    if (!_available) return;
    for (final json in records) {
      try {
        final pair = ControlPair.fromJson(json);
        if (!_revoked.contains(pair.id)) _pairs[pair.id] = pair;
      } catch (_) {
        /* Fail closed. */
      }
    }
    _initialized = true;
    _subscription = events.listen(
      (event) {
        if (event is! ChatMessageReceived ||
            !enabled ||
            _pending >= 16 ||
            !event.message.text.startsWith(ControlCodec.prefix)) {
          return;
        }
        final epoch = _receptionEpoch;
        _pending++;
        _work = _work
            .then((_) => _receive(event.message, epoch))
            .catchError((Object _) {
              status = 'Control failed; check the streaming device';
              _notify();
            })
            .whenComplete(() => _pending--);
      },
      onError: (Object _) => setEnabled(false),
      onDone: () => setEnabled(false),
    );
    _notify();
  }

  void setEnabled(bool value) {
    ++_receptionEpoch;
    enabled = value && _available && _initialized;
    status = enabled
        ? 'Listening for paired controllers'
        : 'Remote control is off';
    _notify();
  }

  void _requireReady() {
    if (!_available || !_initialized || deviceId.isEmpty) {
      throw StateError('Unlock the vault and initialize remote control first.');
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final done = Completer<T>();
    _work = _work.catchError((Object _) {}).then((_) async {
      try {
        done.complete(await action());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  Future<String> createPairing({
    required String channel,
    required String roomId,
    required String userId,
  }) => _enqueue(() async {
    _requireReady();
    if (_pairs.length >= 10) {
      throw StateError('At most 10 devices may be paired.');
    }
    final secret = await AesGcm.with256bits().newSecretKey();
    final pair = ControlPair.fromJson(
      ControlPair(
        id: const Uuid().v4(),
        target: deviceId,
        channel: channel.toLowerCase(),
        roomId: roomId,
        userId: userId,
        key: base64UrlEncode(await secret.extractBytes()),
      ).toJson(),
    );
    _requireReady();
    await _store.putJson('control_pair', pair.id, pair.toJson());
    _requireReady();
    _pairs[pair.id] = pair;
    _notify();
    return jsonEncode(pair.toJson(includeCounters: false));
  });

  Future<void> importPairing(String value) => _enqueue(() async {
    _requireReady();
    if (value.length > 2048 || _pairs.length >= 10) {
      throw StateError('Cannot import pairing.');
    }
    final pair = ControlPair.fromJson(
      Map<String, Object?>.from(jsonDecode(value) as Map),
    );
    if (_pairs.containsKey(pair.id) || _revoked.contains(pair.id)) {
      throw StateError('Already paired or revoked; create a new pairing.');
    }
    await _store.putJson('control_pair', pair.id, pair.toJson());
    _requireReady();
    _pairs[pair.id] = pair;
    _notify();
  });

  Future<void> revoke(String id) async {
    _requireReady();
    if (!_pairs.containsKey(id) && !_revoked.contains(id)) {
      throw StateError('Unknown pairing.');
    }
    // Stop accepting immediately, while ordering durable changes after any
    // in-flight counter write. Write the marker first so an interrupted delete
    // cannot resurrect the pairing at the next initialization.
    _revoked.add(id);
    _pairs.remove(id);
    _notify();
    await _enqueue(() async {
      _requireReady();
      await _store.putJson('control_revocation', id, {'id': id});
      await _store.delete('control_pair', id);
    });
  }

  Future<String> prepare(
    String id,
    ControlAction action,
    String authenticatedUserId,
  ) => _enqueue(() async {
    _requireReady();
    final pair = _pairs[id];
    if (pair == null || pair.userId != authenticatedUserId) {
      throw StateError('The paired Twitch account must be signed in.');
    }
    final next = pair.counters(sent: pair.sent + 1);
    await _store.putJson('control_pair', id, next.toJson());
    _requireReady();
    if (_revoked.contains(id)) {
      throw StateError('Pairing is no longer active.');
    }
    _pairs[id] = next;
    final envelope = await _codec.encode(next, action, DateTime.now());
    _requireReady();
    if (_revoked.contains(id)) {
      throw StateError('Pairing is no longer active.');
    }
    return envelope;
  });

  bool _canReceive(int epoch, String id) =>
      enabled &&
      epoch == _receptionEpoch &&
      _available &&
      !_revoked.contains(id) &&
      _pairs.containsKey(id);

  Future<void> _receive(ChatMessage message, int epoch) async {
    if (!enabled || !_available || epoch != _receptionEpoch) return;
    final pieces = message.text.split(' ');
    if (pieces.length != 3) return;
    final pair = _pairs[pieces[1]];
    if (pair == null) return;
    final now = DateTime.now();
    if (_lastAccepted != null &&
        now.difference(_lastAccepted!) < const Duration(milliseconds: 500)) {
      return;
    }
    final verified = await _codec.decode(pair, message, deviceId, now);
    if (verified == null || !_canReceive(epoch, pair.id)) return;
    final next = pair.counters(received: verified.sequence);
    await _store.putJson('control_pair', pair.id, next.toJson());
    if (_available &&
        !_revoked.contains(pair.id) &&
        _pairs.containsKey(pair.id)) {
      // Keep the durable sequence in memory even if listening was switched off
      // during the write. A later send must not overwrite it with an old value.
      _pairs[pair.id] = next;
    }
    if (!_canReceive(epoch, pair.id)) return;
    _lastAccepted = now;
    await apply(verified.action);
    if (!_canReceive(epoch, pair.id)) return;
    status =
        'Applied ${verified.action.command.name} from paired Twitch account';
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    enabled = false;
    ++_receptionEpoch;
    _subscription?.cancel();
    _pairs.clear();
    super.dispose();
  }
}
