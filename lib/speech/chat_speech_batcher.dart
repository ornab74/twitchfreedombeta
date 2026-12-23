import 'dart:async';
import 'dart:collection';

import 'speech_settings.dart';
import 'tts_queue.dart';

final class SpeechBatch {
  const SpeechBatch({
    required this.id,
    required this.text,
    required this.createdAt,
  });
  final String id;
  final String text;
  final DateTime createdAt;
}

/// Groups only adjacent messages from one user in one channel. The inactivity
/// timer may extend, but a fixed five-second deadline prevents a prolific user
/// from postponing a group forever. A different speaker flushes immediately.
final class ChatSpeechBatcher {
  ChatSpeechBatcher({
    required this._onBatch,
    this._onChanged,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final void Function(SpeechBatch) _onBatch;
  final void Function()? _onChanged;
  final DateTime Function() _clock;
  final LinkedHashSet<String> _seen = LinkedHashSet<String>();
  SpeechSettings _settings = const SpeechSettings();
  Timer? _timer;
  Timer? _maximumTimer;
  String? _speakerKey;
  String _speaker = '';
  String _id = '';
  DateTime? _createdAt;
  final List<String> _parts = <String>[];
  int _characters = 0;
  bool _closed = false;

  int get pendingMessages => _parts.length;
  bool get hasPending => _parts.isNotEmpty;

  void configure(SpeechSettings settings) {
    clear();
    _settings = settings.copyWith();
  }

  bool add({
    required String id,
    required String channel,
    required String userId,
    required String username,
    required String text,
    required DateTime createdAt,
  }) {
    final key = '$channel:$id';
    if (_closed ||
        !_settings.enabled ||
        id.isEmpty ||
        key.length > 256 ||
        _seen.contains(key)) {
      return false;
    }
    if (text.trimLeft().startsWith('!tf1')) return false;
    final body = String.fromCharCodes(speechText(text).runes.take(520));
    final now = _clock();
    if (body.isEmpty ||
        now.difference(createdAt).inSeconds > _settings.maxAgeSeconds ||
        createdAt.isAfter(now.add(const Duration(seconds: 30)))) {
      return false;
    }
    _seen.add(key);
    while (_seen.length > 512) {
      _seen.remove(_seen.first);
    }
    final speakerKey = '$channel:$userId';
    final count = body.runes.length;
    if (hasPending &&
        (_speakerKey != speakerKey ||
            _parts.length >= 8 ||
            _characters + count + 2 > 520)) {
      flush();
    }
    if (!hasPending) {
      _speakerKey = speakerKey;
      _speaker = String.fromCharCodes(speechText(username).runes.take(60));
      _id = key;
      _createdAt = createdAt;
      _maximumTimer = Timer(const Duration(seconds: 5), flush);
    }
    _parts.add(body);
    _characters += count + 2;
    _timer?.cancel();
    if (_settings.groupWindowMilliseconds == 0) {
      flush();
    } else {
      _timer = Timer(
        Duration(milliseconds: _settings.groupWindowMilliseconds),
        flush,
      );
      _onChanged?.call();
    }
    return true;
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    _maximumTimer?.cancel();
    _maximumTimer = null;
    if (!hasPending || _closed) return;
    final content = _parts.join('. ');
    final batch = SpeechBatch(
      id: _id,
      text: _settings.readUsernames && _speaker.isNotEmpty
          ? '$_speaker says: $content'
          : content,
      createdAt: _createdAt!,
    );
    _resetPending();
    _onBatch(batch);
    _onChanged?.call();
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _maximumTimer?.cancel();
    _maximumTimer = null;
    _resetPending();
    _seen.clear();
    _onChanged?.call();
  }

  void _resetPending() {
    _parts.clear();
    _characters = 0;
    _speakerKey = null;
    _speaker = '';
    _id = '';
    _createdAt = null;
  }

  void close() {
    _closed = true;
    clear();
  }
}
