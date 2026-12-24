import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:twitch_freedom_ultra/core/result.dart';
import 'package:twitch_freedom_ultra/core/secure_log.dart';
import 'package:twitch_freedom_ultra/security/vault.dart';
import 'package:twitch_freedom_ultra/twitch/helix.dart';
import 'package:twitch_freedom_ultra/twitch/twitch_auth.dart';

void main() {
  test(
    'cancelled chat context makes no outbound request or vault read',
    () async {
      final log = SecureLog();
      final auth = TwitchAuthService(
        vault: VaultRepository(log: log),
        log: log,
      );
      var requests = 0;
      final helix = TwitchHelixService(
        auth: auth,
        log: log,
        client: MockClient((_) async {
          requests++;
          throw StateError('No request expected');
        }),
      );
      addTearDown(auth.dispose);
      addTearDown(helix.dispose);
      final result = await helix.sendChat(
        '42',
        'hello',
        isContextCurrent: () => false,
      );
      expect(result, isA<AppError<ChatSendReceipt>>());
      expect(
        (result as AppError<ChatSendReceipt>).error.code,
        'chat_context_changed',
      );
      expect(requests, 0);
    },
  );

  test('accepts an affirmative Twitch chat-send receipt', () {
    final receipt = decodeChatSendReceipt(
      '{"data":[{"message_id":"sent-123","is_sent":true}]}',
    );

    expect(receipt.messageId, 'sent-123');
  });

  test('rejects HTTP-success payloads Twitch marked as dropped', () {
    expect(
      () => decodeChatSendReceipt(
        '{"data":[{"message_id":"","is_sent":false,'
        '"drop_reason":{"code":"msg_duplicate",'
        '"message":"That message is not unique."}}]}',
      ),
      throwsA(
        isA<AppFailure>().having(
          (AppFailure value) => value.message,
          'message',
          'That message is not unique.',
        ),
      ),
    );
  });

  test('rejects a malformed or missing receipt', () {
    expect(() => decodeChatSendReceipt('{"data":[]}'), throwsFormatException);
  });
}
