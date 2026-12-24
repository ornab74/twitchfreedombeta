import 'dart:convert';

enum StudioTopology { local, cloud }

enum StudioLayout { single, split, grid, pictureInPicture, portrait }

enum StudioLatency { resilient, balanced, ultraLive }

enum StudioPhase { idle, preview, connecting, sending, failed }

enum OverlayKind { lowerThird, chat, status, title }

enum InsetBackground { off, chromaKey }

/// Normalized placement. Chroma key uses the cloud compositor; a person
/// segmentation model is deliberately not implied by this setting.
final class StudioInset {
  const StudioInset({
    this.x = 0.70,
    this.y = 0.65,
    this.width = 0.25,
    this.height = 0.30,
    this.background = InsetBackground.off,
    this.chromaColor = '#00FF00',
    this.similarity = 0.12,
  });
  final double x;
  final double y;
  final double width;
  final double height;
  final InsetBackground background;
  final String chromaColor;
  final double similarity;
  StudioInset copyWith({
    double? x,
    double? y,
    double? width,
    double? height,
    InsetBackground? background,
    double? similarity,
  }) {
    final w = (width ?? this.width).clamp(0.05, 1.0).toDouble();
    final h = (height ?? this.height).clamp(0.05, 1.0).toDouble();
    return StudioInset(
      x: (x ?? this.x).clamp(0.0, 1.0 - w).toDouble(),
      y: (y ?? this.y).clamp(0.0, 1.0 - h).toDouble(),
      width: w,
      height: h,
      background: background ?? this.background,
      chromaColor: chromaColor,
      similarity: (similarity ?? this.similarity).clamp(0.01, 1.0).toDouble(),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'background_removal': background == InsetBackground.chromaKey
        ? 'chroma_key'
        : 'off',
    'chroma_color': chromaColor,
    'chroma_similarity': similarity,
  };
  factory StudioInset.fromJson(Map<String, Object?> json) {
    final color = json['chroma_color'] as String? ?? '#00FF00';
    final base = StudioInset(
      background: json['background_removal'] == 'chroma_key'
          ? InsetBackground.chromaKey
          : InsetBackground.off,
      chromaColor: RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)
          ? color
          : '#00FF00',
    );
    return base.copyWith(
      x: _finite(json['x'], 0.70),
      y: _finite(json['y'], 0.65),
      width: _finite(json['width'], 0.25),
      height: _finite(json['height'], 0.30),
      similarity: _finite(json['chroma_similarity'], 0.12),
    );
  }
}

/// Bounded budgets: ultra-live trades recovery capacity for latency.
final class BufferPolicy {
  const BufferPolicy(
    this.targetMs,
    this.maximumMs,
    this.maximumBytes,
    this.videoBitrateKbps,
  );
  final int targetMs;
  final int maximumMs;
  final int maximumBytes;
  final int videoBitrateKbps;
  static BufferPolicy forLatency(StudioLatency latency) => switch (latency) {
    StudioLatency.resilient => const BufferPolicy(
      2500,
      6000,
      8 * 1024 * 1024,
      3500,
    ),
    StudioLatency.balanced => const BufferPolicy(
      1000,
      3000,
      4 * 1024 * 1024,
      3500,
    ),
    StudioLatency.ultraLive => const BufferPolicy(200, 1000, 1024 * 1024, 4500),
  };
}

final class StreamDestination {
  const StreamDestination({
    required this.id,
    required this.name,
    required this.platform,
    required this.url,
    required this.streamKey,
    this.enabled = true,
  });
  final String id;
  final String name;
  final String platform;
  final String url;
  final String streamKey;
  final bool enabled;

  Uri publishUri({bool allowInsecure = false}) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'rtmps' && !(allowInsecure && uri.scheme == 'rtmp'))) {
      throw const FormatException(
        'Use an RTMPS server URL without credentials, query, or fragment.',
      );
    }
    if (url.length > 512 ||
        streamKey.isEmpty ||
        streamKey.length > 512 ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(streamKey)) {
      throw const FormatException(
        'Enter a valid stream key (maximum 512 characters).',
      );
    }
    return uri.replace(
      pathSegments: <String>[
        ...uri.pathSegments.where((segment) => segment.isNotEmpty),
        streamKey,
      ],
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'platform': platform,
    'url': url,
    'streamKey': streamKey,
    'enabled': enabled,
  };
  Map<String, Object?> toCloudJson() => <String, Object?>{
    'id': id,
    'platform': platform,
    'url': url,
    'stream_key': streamKey,
    'enabled': enabled,
  };
  factory StreamDestination.fromJson(Map<String, Object?> json) =>
      StreamDestination(
        id: _text(json['id'], 80),
        name: _text(json['name'], 80),
        platform: _text(json['platform'], 20),
        url: _text(json['url'], 512),
        streamKey: _text(json['streamKey'], 512),
        enabled: json['enabled'] != false,
      );
  @override
  String toString() =>
      'StreamDestination($id, $platform, credentials redacted)';
}

final class StudioOverlay {
  const StudioOverlay({
    required this.id,
    required this.kind,
    required this.text,
    this.enabled = true,
    this.opacity = 0.85,
    this.accentArgb = 0xFF60E8C6,
  });
  final String id;
  final OverlayKind kind;
  final String text;
  final bool enabled;
  final double opacity;
  final int accentArgb;
  StudioOverlay copyWith({String? text, bool? enabled, double? opacity}) =>
      StudioOverlay(
        id: id,
        kind: kind,
        text: text ?? this.text,
        enabled: enabled ?? this.enabled,
        opacity: (opacity ?? this.opacity).clamp(0.1, 1).toDouble(),
        accentArgb: accentArgb,
      );
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind.name,
    'text': text,
    'enabled': enabled,
    'opacity': opacity,
    'accentArgb': accentArgb,
  };
  factory StudioOverlay.fromJson(Map<String, Object?> json) => StudioOverlay(
    id: _text(json['id'], 80),
    kind: _enum(OverlayKind.values, json['kind'], OverlayKind.title),
    text: _text(json['text'], 400),
    enabled: json['enabled'] != false,
    opacity: _finite(json['opacity'], 0.85).clamp(0.1, 1).toDouble(),
    accentArgb: (json['accentArgb'] as num?)?.toInt() ?? 0xFF60E8C6,
  );
}

final class StudioScene {
  StudioScene({
    required this.id,
    required this.name,
    required this.layout,
    this.inset = const StudioInset(),
    List<String> sourceIds = const <String>[],
    List<StudioOverlay> overlays = const <StudioOverlay>[],
  }) : sourceIds = List<String>.unmodifiable(sourceIds.take(5)),
       overlays = List<StudioOverlay>.unmodifiable(overlays.take(8));
  final String id;
  final String name;
  final StudioLayout layout;
  final StudioInset inset;
  final List<String> sourceIds;
  final List<StudioOverlay> overlays;
  String get cloudLayout => switch (layout) {
    StudioLayout.pictureInPicture => 'pip',
    StudioLayout.portrait => 'single',
    _ => layout.name,
  };
  bool get complete => switch (layout) {
    StudioLayout.split ||
    StudioLayout.pictureInPicture => sourceIds.length == 2,
    StudioLayout.single || StudioLayout.portrait => sourceIds.length == 1,
    StudioLayout.grid => sourceIds.isNotEmpty,
  };

  int get sourceLimit => switch (layout) {
    StudioLayout.single || StudioLayout.portrait => 1,
    StudioLayout.split || StudioLayout.pictureInPicture => 2,
    StudioLayout.grid => 5,
  };
  StudioScene copyWith({
    StudioLayout? layout,
    List<String>? sourceIds,
    StudioInset? inset,
    List<StudioOverlay>? overlays,
    String? name,
  }) => StudioScene(
    id: id,
    name: name ?? this.name,
    layout: layout ?? this.layout,
    inset: inset ?? this.inset,
    sourceIds: sourceIds ?? this.sourceIds,
    overlays: overlays ?? this.overlays,
  );
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'layout': layout.name,
    'inset': inset.toJson(),
    'sourceIds': sourceIds,
    'overlays': overlays.map((o) => o.toJson()).toList(),
  };
  factory StudioScene.fromJson(Map<String, Object?> json) => StudioScene(
    id: _text(json['id'], 80),
    name: _text(json['name'], 80),
    layout: _enum(StudioLayout.values, json['layout'], StudioLayout.single),
    inset: StudioInset.fromJson(
      json['inset'] is Map
          ? Map<String, Object?>.from(json['inset']! as Map<Object?, Object?>)
          : <String, Object?>{},
    ),
    sourceIds: (json['sourceIds'] as List<Object?>? ?? const <Object?>[])
        .whereType<String>()
        .take(5)
        .map((s) => _text(s, 80))
        .toList(),
    overlays: _maps(
      json['overlays'],
    ).take(8).map(StudioOverlay.fromJson).toList(),
  );
}

final class StudioFeed {
  const StudioFeed({
    required this.id,
    required this.name,
    this.connected = false,
    this.batteryPercent,
    this.muted = false,
  });
  final String id;
  final String name;
  final bool connected;
  final int? batteryPercent;
  final bool muted;
}

final class DesktopCaptureSettings {
  const DesktopCaptureSettings({
    this.linuxDevice = '/dev/video0',
    this.appleCameraIndex = 0,
    this.appleMicrophoneIndex = 0,
    this.windowsCamera = '',
    this.windowsMicrophone = '',
  });
  final String linuxDevice;
  final int appleCameraIndex;
  final int appleMicrophoneIndex;
  final String windowsCamera;
  final String windowsMicrophone;
  Map<String, Object?> toJson() => <String, Object?>{
    'linuxDevice': linuxDevice,
    'appleCameraIndex': appleCameraIndex,
    'appleMicrophoneIndex': appleMicrophoneIndex,
    'windowsCamera': windowsCamera,
    'windowsMicrophone': windowsMicrophone,
  };
  factory DesktopCaptureSettings.fromJson(Map<String, Object?> json) =>
      DesktopCaptureSettings(
        linuxDevice: _text(json['linuxDevice'] ?? '/dev/video0', 80),
        appleCameraIndex: ((json['appleCameraIndex'] as num?)?.toInt() ?? 0)
            .clamp(0, 32)
            .toInt(),
        appleMicrophoneIndex:
            ((json['appleMicrophoneIndex'] as num?)?.toInt() ?? 0)
                .clamp(0, 32)
                .toInt(),
        windowsCamera: _text(json['windowsCamera'], 120),
        windowsMicrophone: _text(json['windowsMicrophone'], 120),
      );
}

final class StudioSettings {
  StudioSettings({
    this.topology = StudioTopology.local,
    this.latency = StudioLatency.balanced,
    this.monitorEnabled = false,
    this.autoGainEnabled = false,
    this.allowInsecureRtmp = false,
    this.muted = false,
    this.gainDb = 0,
    this.cloudBaseUrl = '',
    this.cloudOwnerToken = '',
    this.cloudStreamId = '',
    this.cloudDeviceId = '',
    this.cloudDeviceToken = '',
    this.cloudIngestUrl = '',
    this.activeSceneId = 'main',
    this.capture = const DesktopCaptureSettings(),
    List<StreamDestination> destinations = const <StreamDestination>[],
    List<StudioScene>? scenes,
  }) : destinations = List<StreamDestination>.unmodifiable(
         destinations.take(10),
       ),
       scenes = List<StudioScene>.unmodifiable((scenes ?? defaults()).take(12));
  final StudioTopology topology;
  final StudioLatency latency;
  final bool monitorEnabled;
  final bool autoGainEnabled;
  final bool allowInsecureRtmp;
  final bool muted;
  final double gainDb;
  final String cloudBaseUrl;
  final String cloudOwnerToken;
  final String cloudStreamId;
  final String cloudDeviceId;
  final String cloudDeviceToken;
  final String cloudIngestUrl;
  final String activeSceneId;
  final DesktopCaptureSettings capture;
  final List<StreamDestination> destinations;
  final List<StudioScene> scenes;
  StudioScene get activeScene => scenes.firstWhere(
    (s) => s.id == activeSceneId,
    orElse: () => scenes.isEmpty ? defaults().first : scenes.first,
  );
  List<StreamDestination> get activeDestinations =>
      destinations.where((d) => d.enabled).toList(growable: false);
  static List<StudioScene> defaults() => <StudioScene>[
    StudioScene(
      id: 'main',
      name: 'Main stage',
      layout: StudioLayout.single,
      overlays: const <StudioOverlay>[
        StudioOverlay(
          id: 'title',
          kind: OverlayKind.lowerThird,
          text: 'Twitch Freedom · Live studio',
        ),
        StudioOverlay(
          id: 'chat',
          kind: OverlayKind.chat,
          text: '',
          enabled: false,
        ),
        StudioOverlay(id: 'status', kind: OverlayKind.status, text: 'LIVE'),
      ],
    ),
    StudioScene(id: 'duo', name: 'Conversation', layout: StudioLayout.split),
    StudioScene(id: 'grid', name: 'Orchestra', layout: StudioLayout.grid),
    StudioScene(
      id: 'portrait',
      name: 'Portrait',
      layout: StudioLayout.portrait,
    ),
    StudioScene(
      id: 'pip',
      name: 'Picture in picture',
      layout: StudioLayout.pictureInPicture,
    ),
  ];

  void validateForPublish() {
    if (topology == StudioTopology.local &&
        activeScene.layout != StudioLayout.single &&
        activeScene.layout != StudioLayout.portrait) {
      throw const FormatException(
        'Multi-feed layouts require cloud mode. Local capture supports single-camera and portrait output.',
      );
    }
    if (topology == StudioTopology.local && activeDestinations.length > 2) {
      throw const FormatException(
        'Local mode supports at most two enabled destinations.',
      );
    }
    if (topology == StudioTopology.local && activeDestinations.isEmpty) {
      throw const FormatException(
        'Add and enable an output destination first.',
      );
    }
    for (final d in activeDestinations) {
      d.publishUri(allowInsecure: allowInsecureRtmp);
    }
    if (!gainDb.isFinite || gainDb < -30 || gainDb > 6) {
      throw const FormatException('Audio gain must be between -30 and +6 dB.');
    }
    if (topology == StudioTopology.cloud) {
      if (activeScene.layout == StudioLayout.portrait) {
        throw const FormatException(
          'Portrait program output is local-only; cloud composition is 1280×720 landscape.',
        );
      }
      final ingest = Uri.tryParse(cloudIngestUrl);
      final base = Uri.tryParse(cloudBaseUrl);
      if (ingest == null ||
          base == null ||
          ingest.scheme != 'wss' ||
          base.scheme != 'https' ||
          ingest.host != base.host ||
          (ingest.hasPort ? ingest.port : 443) !=
              (base.hasPort ? base.port : 443) ||
          ingest.userInfo.isNotEmpty ||
          ingest.hasQuery ||
          ingest.hasFragment ||
          cloudDeviceToken.isEmpty ||
          !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(cloudStreamId) ||
          !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(cloudDeviceId) ||
          ingest.path != '/stream/$cloudStreamId/$cloudDeviceId') {
        throw const FormatException(
          'Register this device with your HTTPS cloud studio first.',
        );
      }
    }
  }

  StudioSettings copyWith({
    StudioTopology? topology,
    StudioLatency? latency,
    bool? monitorEnabled,
    bool? autoGainEnabled,
    bool? allowInsecureRtmp,
    bool? muted,
    double? gainDb,
    String? cloudBaseUrl,
    String? cloudOwnerToken,
    String? cloudStreamId,
    String? cloudDeviceId,
    String? cloudDeviceToken,
    String? cloudIngestUrl,
    String? activeSceneId,
    DesktopCaptureSettings? capture,
    List<StreamDestination>? destinations,
    List<StudioScene>? scenes,
  }) => StudioSettings(
    topology: topology ?? this.topology,
    latency: latency ?? this.latency,
    monitorEnabled: monitorEnabled ?? this.monitorEnabled,
    autoGainEnabled: autoGainEnabled ?? this.autoGainEnabled,
    allowInsecureRtmp: allowInsecureRtmp ?? this.allowInsecureRtmp,
    muted: muted ?? this.muted,
    gainDb: gainDb ?? this.gainDb,
    cloudBaseUrl: cloudBaseUrl ?? this.cloudBaseUrl,
    cloudOwnerToken: cloudOwnerToken ?? this.cloudOwnerToken,
    cloudStreamId: cloudStreamId ?? this.cloudStreamId,
    cloudDeviceId: cloudDeviceId ?? this.cloudDeviceId,
    cloudDeviceToken: cloudDeviceToken ?? this.cloudDeviceToken,
    cloudIngestUrl: cloudIngestUrl ?? this.cloudIngestUrl,
    activeSceneId: activeSceneId ?? this.activeSceneId,
    capture: capture ?? this.capture,
    destinations: destinations ?? this.destinations,
    scenes: scenes ?? this.scenes,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'version': 1,
    'topology': topology.name,
    'latency': latency.name,
    'monitorEnabled': monitorEnabled,
    'autoGainEnabled': autoGainEnabled,
    'allowInsecureRtmp': allowInsecureRtmp,
    'muted': muted,
    'gainDb': gainDb,
    'cloudBaseUrl': cloudBaseUrl,
    'cloudOwnerToken': cloudOwnerToken,
    'cloudStreamId': cloudStreamId,
    'cloudDeviceId': cloudDeviceId,
    'cloudDeviceToken': cloudDeviceToken,
    'cloudIngestUrl': cloudIngestUrl,
    'activeSceneId': activeSceneId,
    'capture': capture.toJson(),
    'destinations': destinations.map((d) => d.toJson()).toList(),
    'scenes': scenes.map((s) => s.toJson()).toList(),
  };
  factory StudioSettings.fromJson(Map<String, Object?> json) {
    final scenes = _maps(
      json['scenes'],
    ).take(12).map(StudioScene.fromJson).toList();
    return StudioSettings(
      topology: _enum(
        StudioTopology.values,
        json['topology'],
        StudioTopology.local,
      ),
      latency: _enum(
        StudioLatency.values,
        json['latency'],
        StudioLatency.balanced,
      ),
      monitorEnabled: json['monitorEnabled'] == true,
      autoGainEnabled: json['autoGainEnabled'] == true,
      allowInsecureRtmp: json['allowInsecureRtmp'] == true,
      muted: json['muted'] == true,
      gainDb: _finite(json['gainDb'], 0).clamp(-30, 6).toDouble(),
      cloudBaseUrl: _text(json['cloudBaseUrl'], 2048),
      cloudOwnerToken: _text(json['cloudOwnerToken'], 512),
      cloudStreamId: _text(json['cloudStreamId'], 80),
      cloudDeviceId: _text(json['cloudDeviceId'], 80),
      cloudDeviceToken: _text(json['cloudDeviceToken'], 512),
      cloudIngestUrl: _text(json['cloudIngestUrl'], 2048),
      activeSceneId: _text(json['activeSceneId'] ?? 'main', 80),
      capture: DesktopCaptureSettings.fromJson(
        json['capture'] is Map
            ? Map<String, Object?>.from(
                json['capture']! as Map<Object?, Object?>,
              )
            : <String, Object?>{},
      ),
      destinations: _maps(
        json['destinations'],
      ).take(10).map(StreamDestination.fromJson).toList(),
      scenes: scenes.isEmpty ? null : scenes,
    );
  }
  @override
  String toString() => 'StudioSettings(${topology.name}, credentials redacted)';
}

T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) =>
    values.firstWhere((v) => v.name == raw, orElse: () => fallback);
String _text(Object? raw, int maximum) {
  final text = raw is String ? raw : '';
  return String.fromCharCodes(
    text
        .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'), '')
        .runes
        .take(maximum),
  );
}

double _finite(Object? raw, double fallback) {
  final value = raw is num ? raw.toDouble() : fallback;
  return value.isFinite ? value : fallback;
}

Iterable<Map<String, Object?>> _maps(Object? raw) => raw is List
    ? raw.whereType<Map<Object?, Object?>>().map(
        (v) => Map<String, Object?>.from(v),
      )
    : const <Map<String, Object?>>[];
StudioSettings decodeStudioSettings(String json) {
  if (utf8.encode(json).length > 128 * 1024) {
    throw const FormatException('Studio settings exceed the size limit.');
  }
  return StudioSettings.fromJson(
    Map<String, Object?>.from(jsonDecode(json) as Map<Object?, Object?>),
  );
}
