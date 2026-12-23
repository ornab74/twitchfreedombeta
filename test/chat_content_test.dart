import 'dart:async';
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:twitch_freedom_ultra/chat/safe_chat_content.dart';

void main() {
  test(
    'emotes wait for a bounded download slot instead of disappearing',
    () async {
      final pending = Queue<Completer<void>>();
      var active = 0;
      var peak = 0;
      var requests = 0;
      final cache = EmoteCache(
        client: MockClient((request) async {
          expect(request.url.host, 'static-cdn.jtvnw.net');
          expect(request.followRedirects, isFalse);
          requests++;
          active++;
          if (active > peak) peak = active;
          final gate = Completer<void>();
          pending.add(gate);
          await gate.future;
          active--;
          return http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );
      addTearDown(cache.close);
      final results = List.generate(6, (i) => cache.load('$i'));
      expect(identical(results[0], cache.load('0')), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(requests, 4);
      while (pending.isNotEmpty) {
        pending.removeFirst().complete();
        await Future<void>.delayed(Duration.zero);
      }
      expect(
        (await Future.wait(results)).every((value) => value?.length == 3),
        isTrue,
      );
      expect(requests, 6);
      expect(peak, 4);
      expect(await cache.load('0'), [1, 2, 3]);
      expect(requests, 6);
    },
  );

  test('unsupported emote responses remain plain text fallbacks', () async {
    final cache = EmoteCache(
      client: MockClient(
        (_) async => http.Response(
          '<svg/>',
          200,
          headers: {'content-type': 'image/svg+xml'},
        ),
      ),
    );
    addTearDown(cache.close);
    expect(await cache.load('25'), isNull);
  });

  test('native chat preserves markup as plain text and bounds Unicode', () {
    expect(plainChatText('<b>hello</b>'), '<b>hello</b>');
    expect(plainChatText('a\u202eb\nc'), 'a b c');
    expect(plainChatText('🙂' * 600).runes.length, 500);
  });
  test('emote positions preserve text and non-BMP characters', () {
    final fragments = chatFragments('🙂 Kappa hi', '25:2-6');
    expect(fragments.map((p) => p.text).join(), '🙂 Kappa hi');
    expect(fragments[1].emoteId, '25');
    expect(fragments[1].text, 'Kappa');
  });
  test('overlapping and out of range emotes cannot discard text', () {
    final fragments = chatFragments('Kappa hi', '25:0-4,1-5,99-100');
    expect(fragments.map((p) => p.text).join(), 'Kappa hi');
    expect(fragments.where((p) => p.emoteId != null).length, 1);
    expect(twitchEmoteUri('../avatar'), isNull);
    expect(twitchEmoteUri('25')?.host, 'static-cdn.jtvnw.net');
  });
}
