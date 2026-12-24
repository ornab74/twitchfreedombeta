import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/core/models.dart';

void main() {
  test(
    'viewer preferences round-trip and ignore obsolete assistant settings',
    () {
      const original = AppPreferences(
        theme: ThemeProfile.oledVoid,
        drawerOpen: false,
        showStreamTitles: false,
        reduceMotion: true,
        autoLockMinutes: 5,
        preferredQuality: '1080p60',
        videoAcceleration: VideoAcceleration.hardwareGpu,
      );
      final stored = original.toJson()
        ..['ai'] = <String, Object?>{'enabled': true, 'backend': 'obsolete'};
      final restored = AppPreferences.fromJson(stored);
      expect(restored.toJson(), original.toJson());
      expect(restored.toJson().containsKey('ai'), isFalse);
    },
  );

  test(
    'old chat records retain canonical text and discard generated metadata',
    () {
      final stored = <String, Object?>{
        'id': 'm1',
        'channel': 'channel',
        'user': 'user',
        'text': 'canonical original',
        'timestamp': DateTime.utc(2026).toIso8601String(),
        'tags': <String, String>{'user-id': '123'},
        'mood': 'obsolete-value',
        'softenedText': 'generated alternative',
        'harmConfidence': 0.9,
      };
      final message = ChatMessage.fromJson(stored);
      expect(message.text, 'canonical original');
      expect(message.tags['user-id'], '123');
      expect(message.toJson().containsKey('softenedText'), isFalse);
      expect(message.toJson().containsKey('mood'), isFalse);
    },
  );

  test('discovery preference copyWith preserves untouched fields', () {
    const original = DiscoveryPreference(
      categories: <String>['Science & Technology'],
      languages: <String>['en'],
      excludedChannels: <String>['blocked_channel'],
      technicalWeight: .8,
      preferLowResource: true,
    );
    final changed = original.copyWith(
      categories: <String>['Software and Game Development'],
    );
    expect(changed.categories, <String>['Software and Game Development']);
    expect(changed.languages, <String>['en']);
    expect(changed.excludedChannels, <String>['blocked_channel']);
    expect(changed.technicalWeight, closeTo(.8, .0001));
    expect(changed.preferLowResource, isTrue);
  });
}
