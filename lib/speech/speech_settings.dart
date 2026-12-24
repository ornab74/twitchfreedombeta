/// Voice preferences are stored as an encrypted vault record. Microphone
/// permission and capture are deliberately session-only, never auto-started.
final class SpeechSettings {
  const SpeechSettings({
    this.enabled = false,
    this.pauseForSpeech = false,
    this.language = 'en-US',
    this.voiceName = '',
    this.rate = 0.5,
    this.pitch = 1,
    this.volume = 0.8,
    this.quietMilliseconds = 1100,
    this.maxQueue = 30,
    this.maxAgeSeconds = 90,
    this.readUsernames = true,
    this.groupWindowMilliseconds = 2500,
  });

  final bool enabled;
  final bool pauseForSpeech;
  final String language;
  final String voiceName;
  final double rate;
  final double pitch;
  final double volume;
  final int quietMilliseconds;
  final int maxQueue;
  final int maxAgeSeconds;
  final bool readUsernames;
  final int groupWindowMilliseconds;

  SpeechSettings copyWith({
    bool? enabled,
    bool? pauseForSpeech,
    String? language,
    String? voiceName,
    double? rate,
    double? pitch,
    double? volume,
    int? quietMilliseconds,
    int? maxQueue,
    int? maxAgeSeconds,
    bool? readUsernames,
    int? groupWindowMilliseconds,
  }) => SpeechSettings(
    enabled: enabled ?? this.enabled,
    pauseForSpeech: pauseForSpeech ?? this.pauseForSpeech,
    language: language ?? this.language,
    voiceName: voiceName ?? this.voiceName,
    rate: (rate ?? this.rate).clamp(0.1, 1).toDouble(),
    pitch: (pitch ?? this.pitch).clamp(0.5, 2).toDouble(),
    volume: (volume ?? this.volume).clamp(0, 1).toDouble(),
    quietMilliseconds: (quietMilliseconds ?? this.quietMilliseconds).clamp(
      300,
      5000,
    ),
    maxQueue: (maxQueue ?? this.maxQueue).clamp(1, 100),
    maxAgeSeconds: (maxAgeSeconds ?? this.maxAgeSeconds).clamp(10, 600),
    readUsernames: readUsernames ?? this.readUsernames,
    groupWindowMilliseconds:
        (groupWindowMilliseconds ?? this.groupWindowMilliseconds).clamp(
          0,
          5000,
        ),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'pauseForSpeech': pauseForSpeech,
    'language': language,
    'voiceName': voiceName,
    'rate': rate,
    'pitch': pitch,
    'volume': volume,
    'quietMilliseconds': quietMilliseconds,
    'maxQueue': maxQueue,
    'maxAgeSeconds': maxAgeSeconds,
    'readUsernames': readUsernames,
    'groupWindowMilliseconds': groupWindowMilliseconds,
  };

  static SpeechSettings fromJson(Map<String, Object?> json) {
    double number(String key, double fallback) {
      final value = json[key];
      return value is num && value.isFinite ? value.toDouble() : fallback;
    }

    final language = json['language'];
    final voiceName = json['voiceName'];
    return const SpeechSettings().copyWith(
      enabled: json['enabled'] == true,
      pauseForSpeech: json['pauseForSpeech'] == true,
      language:
          language is String &&
              RegExp(
                r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){0,2}$',
              ).hasMatch(language)
          ? language
          : 'en-US',
      voiceName: voiceName is String && voiceName.length <= 200
          ? voiceName
          : '',
      rate: number('rate', 0.5),
      pitch: number('pitch', 1),
      volume: number('volume', 0.8),
      quietMilliseconds: number('quietMilliseconds', 1100).round(),
      maxQueue: number('maxQueue', 30).round(),
      maxAgeSeconds: number('maxAgeSeconds', 90).round(),
      readUsernames: json['readUsernames'] != false,
      groupWindowMilliseconds: number('groupWindowMilliseconds', 2500).round(),
    );
  }
}

final class SpeechVoice {
  const SpeechVoice({
    required this.name,
    required this.locale,
    this.quality = '',
  });
  final String name;
  final String locale;
  final String quality;
  String get label => '$name • $locale${quality.isEmpty ? '' : ' • $quality'}';
}
