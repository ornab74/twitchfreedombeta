import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Chat is rendered as native text spans. HTML, SVG and user-supplied image
/// URLs never enter a browser or an HTML interpreter.
String plainChatText(String input, {int maximum = 500}) => String.fromCharCodes(
  input.runes
      .take(maximum)
      .map(
        (rune) =>
            rune < 32 ||
                (rune >= 127 && rune <= 159) ||
                (rune >= 0x202a && rune <= 0x202e) ||
                (rune >= 0x2066 && rune <= 0x2069)
            ? 32
            : rune,
      ),
);

final class ChatFragment {
  const ChatFragment(this.text, {this.emoteId});
  final String text;
  final String? emoteId;
}

final _emoteId = RegExp(r'^[A-Za-z0-9_-]{1,80}$');

Uri? twitchEmoteUri(String id) => _emoteId.hasMatch(id)
    ? Uri.https('static-cdn.jtvnw.net', '/emoticons/v2/$id/static/dark/2.0')
    : null;

/// Twitch supplies inclusive character ranges. Reject malformed, overlapping,
/// oversized and out-of-bounds ranges rather than interpreting any markup.
List<ChatFragment> chatFragments(String raw, String emotes) {
  final runes = raw.runes.take(500).toList(growable: false);
  if (emotes.length > 4096) return [ChatFragment(plainChatText(raw))];
  final ranges = <({int start, int end, String id})>[];
  for (final group in emotes.split('/').take(24)) {
    final colon = group.indexOf(':');
    if (colon < 1) continue;
    final id = group.substring(0, colon);
    if (!_emoteId.hasMatch(id)) continue;
    for (final range in group.substring(colon + 1).split(',').take(24)) {
      final match = RegExp(r'^(\d{1,3})-(\d{1,3})$').firstMatch(range);
      if (match == null) continue;
      final start = int.parse(match[1]!);
      final end = int.parse(match[2]!);
      if (end < start || end >= runes.length || end - start > 100) continue;
      ranges.add((start: start, end: end, id: id));
      if (ranges.length >= 24) break;
    }
    if (ranges.length >= 24) break;
  }
  ranges.sort((a, b) => a.start.compareTo(b.start));
  final result = <ChatFragment>[];
  var cursor = 0;
  for (final range in ranges) {
    if (range.start < cursor) continue;
    if (range.start > cursor) {
      result.add(
        ChatFragment(
          plainChatText(
            String.fromCharCodes(runes.sublist(cursor, range.start)),
          ),
        ),
      );
    }
    result.add(
      ChatFragment(
        plainChatText(
          String.fromCharCodes(runes.sublist(range.start, range.end + 1)),
        ),
        emoteId: range.id,
      ),
    );
    cursor = range.end + 1;
  }
  if (cursor < runes.length) {
    result.add(
      ChatFragment(plainChatText(String.fromCharCodes(runes.sublist(cursor)))),
    );
  }
  return result;
}

/// Fixed CDN, no redirects, bounded downloads, bounded LRU and concurrency.
final class EmoteCache {
  EmoteCache({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _pending = {};
  final Queue<({String id, Completer<Uint8List?> result})> _waiting = Queue();
  int _active = 0;
  bool _closed = false;
  static const maximumBytes = 256 * 1024;
  static const maximumEntries = 64;

  Future<Uint8List?> load(String id) {
    if (_closed || twitchEmoteUri(id) == null) return Future.value();
    final cached = _cache.remove(id);
    if (cached != null) {
      _cache[id] = cached;
      return Future.value(cached);
    }
    if (_pending.containsKey(id)) return _pending[id]!;
    if (_pending.length >= maximumEntries) return Future.value();
    final result = Completer<Uint8List?>();
    _pending[id] = result.future;
    _waiting.add((id: id, result: result));
    _pump();
    return result.future;
  }

  void _pump() {
    while (!_closed && _active < 4 && _waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      _active++;
      unawaited(
        _download(job.id).then(job.result.complete).whenComplete(() {
          _active--;
          _pending.remove(job.id);
          _pump();
        }),
      );
    }
  }

  Future<Uint8List?> _download(String id) async {
    try {
      final request = http.Request('GET', twitchEmoteUri(id)!)
        ..followRedirects = false;
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 5));
      final type = response.headers['content-type']?.split(';').first;
      if (response.statusCode != 200 ||
          !{'image/png', 'image/webp', 'image/gif'}.contains(type) ||
          (response.contentLength ?? 0) > maximumBytes) {
        final subscription = response.stream.listen((_) {});
        await subscription.cancel();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        if (bytes.length + chunk.length > maximumBytes) return null;
        bytes.add(chunk);
      }
      final result = bytes.takeBytes();
      if (_closed || result.isEmpty) return null;
      _cache[id] = result;
      while (_cache.length > maximumEntries) {
        _cache.remove(_cache.keys.first);
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  void close() {
    _closed = true;
    _client.close();
    _cache.clear();
    while (_waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      _pending.remove(job.id);
      job.result.complete(null);
    }
  }
}
