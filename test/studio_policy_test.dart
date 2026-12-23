import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/studio/cloud_studio_client.dart';
import 'package:twitch_freedom_ultra/studio/desktop_publisher.dart';
import 'package:twitch_freedom_ultra/studio/studio_models.dart';

StreamDestination destination(String id, {String scheme = 'rtmps'}) =>
    StreamDestination(
      id: id,
      name: id,
      platform: 'custom',
      url: '$scheme://example.com/live',
      streamKey: 'test-key',
    );
void main() {
  test(
    'local encoder rejects a third enabled output and unsupported layouts',
    () {
      final settings = StudioSettings(
        destinations: <StreamDestination>[destination('a'), destination('b')],
      );
      expect(settings.validateForPublish, returnsNormally);
      expect(
        settings
            .copyWith(
              destinations: <StreamDestination>[
                ...settings.destinations,
                destination('c'),
              ],
            )
            .validateForPublish,
        throwsFormatException,
      );
      expect(
        settings.copyWith(activeSceneId: 'pip').validateForPublish,
        throwsFormatException,
      );
    },
  );
  test('plaintext endpoints require explicit opt-in', () {
    expect(
      () => destination('a', scheme: 'rtmp').publishUri(),
      throwsFormatException,
    );
    expect(
      destination('a', scheme: 'rtmp').publishUri(allowInsecure: true).scheme,
      'rtmp',
    );
    expect(
      () => const StreamDestination(
        id: 'x',
        name: 'x',
        platform: 'custom',
        url: 'rtmps://user:secret@example.com/live',
        streamKey: 'key',
      ).publishUri(),
      throwsFormatException,
    );
  });
  test(
    'studio settings preserve credentials without exposing them in diagnostics',
    () {
      final original = StudioSettings(
        destinations: <StreamDestination>[destination('a')],
      );
      final restored = decodeStudioSettings(jsonEncode(original.toJson()));
      expect(restored.destinations.single.streamKey, 'test-key');
      expect(restored.toString(), isNot(contains('test-key')));
      expect(
        restored.destinations.single.toString(),
        isNot(contains('test-key')),
      );
      expect(
        () => decodeStudioSettings(' ' * (128 * 1024 + 1)),
        throwsFormatException,
      );
    },
  );
  test('cloud ingest credentials are scoped to exact origin and path', () {
    final cloud = StudioSettings(
      topology: StudioTopology.cloud,
      cloudBaseUrl: 'https://studio.example.com',
      cloudStreamId: 'stream',
      cloudDeviceId: 'phone',
      cloudDeviceToken: 'test-secret',
      cloudIngestUrl: 'wss://studio.example.com/stream/stream/phone',
    );
    expect(cloud.validateForPublish, returnsNormally);
    expect(
      cloud
          .copyWith(
            cloudIngestUrl: 'wss://different.example.com/stream/stream/phone',
          )
          .validateForPublish,
      throwsFormatException,
    );
    expect(
      cloud
          .copyWith(cloudIngestUrl: '${cloud.cloudIngestUrl}?token=secret')
          .validateForPublish,
      throwsFormatException,
    );
    final args = DesktopPublisher.buildArguments(cloud, 'linux');
    expect(args.last, 'pipe:1');
    expect(args.join(' '), isNot(contains('test-secret')));
  });
  test(
    'FFmpeg maps dual outputs without shell expressions or embedded overlay text',
    () {
      final settings = StudioSettings(
        destinations: <StreamDestination>[destination('a'), destination('b')],
      );
      final args = DesktopPublisher.buildArguments(
        settings,
        'linux',
        <(StudioOverlay, String)>[
          (
            const StudioOverlay(
              id: 'x',
              kind: OverlayKind.title,
              text: '%{bad-expression}',
            ),
            '/tmp/overlay.txt',
          ),
        ],
      );
      expect(args.where((a) => a.startsWith('rtmps://')).length, 2);
      expect(args, contains('-nostdin'));
      expect(args.join(' '), contains('expansion=none'));
      expect(args.join(' '), isNot(contains('%{bad-expression}')));
      expect(
        () => DesktopPublisher.buildArguments(
          settings.copyWith(
            capture: const DesktopCaptureSettings(
              linuxDevice: 'file:/etc/passwd',
            ),
          ),
          'linux',
        ),
        throwsFormatException,
      );
    },
  );
  test('inset bounds are normalized and survive serialization', () {
    final inset = const StudioInset().copyWith(
      x: 0.95,
      y: 0.99,
      width: 0.5,
      height: 0.4,
      background: InsetBackground.chromaKey,
    );
    expect(inset.x + inset.width, lessThanOrEqualTo(1));
    expect(inset.y + inset.height, lessThanOrEqualTo(1));
    final restored = StudioInset.fromJson(inset.toJson());
    expect(restored.background, InsetBackground.chromaKey);
    expect(restored.x, inset.x);
  });
  test(
    'Clef upload requires explicit consent before opening a connection',
    () async {
      final client = CloudStudioClient(
        baseUrl: 'https://studio.example.com',
        token: 'test-secret',
      );
      await expectLater(
        client.analyzeClip(
          'stream',
          Uint8List.fromList(<int>[1]),
          'video/mp4',
          consented: false,
        ),
        throwsStateError,
      );
      expect(
        () => CloudStudioClient(
          baseUrl: 'http://studio.example.com',
          token: 'test-secret',
        ),
        throwsFormatException,
      );
    },
  );
}
