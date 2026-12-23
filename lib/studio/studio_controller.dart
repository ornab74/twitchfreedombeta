import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../security/vault.dart';
import 'camera_capture.dart';
import 'cloud_studio_client.dart';
import 'desktop_publisher.dart';
import 'studio_health.dart';
import 'studio_models.dart';

final class StudioController extends ChangeNotifier {
  StudioController({required this.vault}) {
    publisher = DesktopPublisher(
      onProgress: _onProgress,
      onStopped: (message) {
        _phase = message == null ? StudioPhase.idle : StudioPhase.failed;
        _error = message;
        _notify();
      },
    );
    camera.addListener(_notify);
  }
  final VaultRepository vault;
  final StudioCamera camera = StudioCamera();
  final StudioHealthMonitor monitor = StudioHealthMonitor();
  late final DesktopPublisher publisher;
  StudioSettings _settings = StudioSettings();
  StudioPhase _phase = StudioPhase.idle;
  StudioHealthSnapshot _health = const StudioHealthSnapshot();
  List<StudioFeed> _feeds = <StudioFeed>[];
  bool _busy = false;
  int _sessionEpoch = 0;
  bool _disposed = false;
  bool _initialized = false;
  bool _cloudLive = false;
  String? _error;
  int? _battery;
  bool _charging = false;
  int _bytes = 0;
  DateTime? _started;
  Timer? _telemetryTimer;
  Timer? _cloudTimer;
  StreamSubscription<BatteryState>? _batterySubscription;
  String _chatText = '';
  double _rmsDb = -90;
  double _peakDb = -90;
  bool _refreshing = false;
  DateTime? _lastProgressNotify;
  Future<void> _writeQueue = Future<void>.value();
  Future<void> _reconfigureQueue = Future<void>.value();

  StudioSettings get settings => _settings;
  StudioPhase get phase => _phase;
  StudioHealthSnapshot get health => _health;
  List<StudioFeed> get feeds => List<StudioFeed>.unmodifiable(_feeds);
  bool get busy => _busy;
  bool get initialized => _initialized;
  bool get broadcasting => publisher.running;
  bool get canBroadcast => publisher.available;
  bool get cloudLive => _cloudLive;
  String? get error => _error;
  int? get batteryPercent => _battery;
  bool get charging => _charging;
  int get bytesSent => _bytes;
  Duration get elapsed =>
      _started == null ? Duration.zero : DateTime.now().difference(_started!);
  String get capabilitySummary => publisher.available
      ? 'Desktop FFmpeg capture · encrypted vault · two local outputs'
      : 'Native camera preview · cloud management · mobile broadcast encoder pending';

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    final saved = await vault.getJson('studio', 'settings-v1');
    if (_disposed) return;
    if (saved != null) _settings = StudioSettings.fromJson(saved);
    _initialized = true;
    final battery = Battery();
    Future<void> refreshBattery() async {
      try {
        _battery = await battery.batteryLevel;
      } catch (_) {
        _battery = null;
      }
      _notify();
    }

    await refreshBattery();
    if (_disposed) return;
    try {
      _batterySubscription = battery.onBatteryStateChanged.listen(
        (state) {
          _charging =
              state == BatteryState.charging || state == BatteryState.full;
          unawaited(refreshBattery());
        },
        onError: (Object _) {
          _battery = null;
          _notify();
        },
      );
    } catch (_) {
      _battery = null;
    }
    _telemetryTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(refreshBattery()),
    );
    _cloudTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_settings.topology == StudioTopology.cloud &&
          _settings.cloudStreamId.isNotEmpty) {
        unawaited(refreshCloud());
      }
    });
    _notify();
  }

  Future<void> saveSettings(StudioSettings next) async {
    if (_disposed || !vault.isUnlocked) {
      throw StateError('Unlock the vault first.');
    }
    // Never change a transport under a running process without restarting it.
    if ((broadcasting || _busy) &&
        (next.topology != _settings.topology ||
            next.cloudBaseUrl != _settings.cloudBaseUrl ||
            next.latency != _settings.latency)) {
      throw StateError(
        'Stop broadcasting before changing topology, origin, or latency.',
      );
    }
    _settings = next;
    final snapshot = next.toJson();
    _writeQueue = _writeQueue
        .catchError((Object _) {})
        .then((_) => vault.putJson('studio', 'settings-v1', snapshot));
    await _writeQueue;
    _notify();
  }

  Future<void> selectScene(String id, {bool allowDraft = false}) async {
    if (!_settings.scenes.any((scene) => scene.id == id)) {
      throw const FormatException('Unknown scene.');
    }
    final selected = _settings.scenes.firstWhere((scene) => scene.id == id);
    if (_settings.topology == StudioTopology.cloud &&
        !selected.complete &&
        !allowDraft) {
      throw const FormatException(
        'Assign all required sources before selecting this cloud scene.',
      );
    }
    await saveSettings(_settings.copyWith(activeSceneId: id));
    if (_settings.topology == StudioTopology.cloud &&
        _settings.cloudStreamId.isNotEmpty &&
        selected.complete) {
      await _pushScene();
    } else if (_settings.topology == StudioTopology.local && broadcasting) {
      await _restartLocal();
    }
  }

  Future<void> setMute(bool value) async {
    await saveSettings(_settings.copyWith(muted: value));
    if (_settings.topology == StudioTopology.cloud &&
        _settings.cloudStreamId.isNotEmpty) {
      await _pushScene();
    } else if (_settings.topology == StudioTopology.local && broadcasting) {
      await _restartLocal();
    }
  }

  Future<void> setGain(double gain) async {
    if (!gain.isFinite || gain < -30 || gain > 6) {
      throw const FormatException('Gain outside -30 to +6 dB.');
    }
    await saveSettings(_settings.copyWith(gainDb: gain));
    if (_settings.topology == StudioTopology.cloud &&
        _settings.cloudStreamId.isNotEmpty) {
      await _pushScene();
    } else if (_settings.topology == StudioTopology.local && broadcasting) {
      await _restartLocal();
    }
  }

  Future<void> updateScene(StudioScene scene) async {
    await saveSettings(
      _settings.copyWith(
        scenes: _settings.scenes
            .map((s) => s.id == scene.id ? scene : s)
            .toList(),
      ),
    );
    if (_settings.topology == StudioTopology.cloud &&
        _settings.cloudStreamId.isNotEmpty &&
        scene.complete) {
      await _pushScene();
    } else if (_settings.topology == StudioTopology.local && broadcasting) {
      await _restartLocal();
    }
  }

  Future<void> setOverlaysEnabled(bool enabled) async {
    final scene = _settings.activeScene;
    await updateScene(
      scene.copyWith(
        overlays: scene.overlays
            .map((o) => o.copyWith(enabled: enabled))
            .toList(),
      ),
    );
  }

  void updateChat(List<ChatMessage> messages) {
    _chatText = messages.reversed
        .take(3)
        .toList()
        .reversed
        .map((message) => '${message.user}: ${message.text}')
        .join('\n');
    publisher.updateChat(_chatText);
  }

  Future<void> _restartLocal() {
    final epoch = _sessionEpoch;
    _reconfigureQueue = _reconfigureQueue.catchError((Object _) {}).then((
      _,
    ) async {
      if (_disposed || epoch != _sessionEpoch) return;
      _busy = true;
      try {
        await publisher.stop();
        if (_disposed || epoch != _sessionEpoch) return;
        _phase = StudioPhase.connecting;
        _notify();
        await publisher.start(_settings, chatText: _chatText);
      } catch (_) {
        _phase = StudioPhase.failed;
        _error =
            'Could not reconnect the encoder after changing the scene or audio.';
        rethrow;
      } finally {
        if (epoch == _sessionEpoch) _busy = false;
        _notify();
      }
    });
    return _reconfigureQueue;
  }

  Future<void> start() async {
    if (_busy || broadcasting) return;
    final epoch = ++_sessionEpoch;
    _busy = true;
    _error = null;
    _phase = StudioPhase.connecting;
    _notify();
    try {
      if (!canBroadcast) {
        throw UnsupportedError(
          'This build has camera preview and management; a native mobile broadcast encoder is required to transmit.',
        );
      }
      _settings.validateForPublish();
      await camera.release();
      final sourceSettings = _settings.topology == StudioTopology.cloud
          ? _settings.copyWith(gainDb: 0, muted: false)
          : _settings;
      await publisher.start(sourceSettings, chatText: _chatText);
      if (epoch != _sessionEpoch || _disposed) return;
      _started = DateTime.now();
      if (_settings.topology == StudioTopology.cloud &&
          _settings.activeDestinations.isNotEmpty) {
        final client = _cloudClient;
        await client.request(
          'PUT',
          '/v1/streams/$_streamId/destinations',
          <String, Object?>{
            'destinations': _settings.activeDestinations
                .map((d) => d.toCloudJson())
                .toList(),
          },
        );
        await _pushScene();
        if (epoch != _sessionEpoch || _disposed) return;
        await client.request(
          'POST',
          '/v1/streams/$_streamId/start',
          <String, Object?>{},
        );
        if (epoch != _sessionEpoch || _disposed) {
          await client.request(
            'POST',
            '/v1/streams/$_streamId/stop',
            <String, Object?>{},
          );
        }
      }
    } catch (failure) {
      await publisher.stop();
      if (epoch != _sessionEpoch || _disposed) return;
      _phase = StudioPhase.failed;
      _error = failure is FormatException
          ? failure.message
          : failure is UnsupportedError
          ? failure.message
          : 'Could not start broadcast. Verify capture, FFmpeg, and destination credentials.';
    } finally {
      if (epoch == _sessionEpoch) _busy = false;
      _notify();
    }
  }

  Future<void> stop({bool stopCloudOutput = true}) async {
    final epoch = ++_sessionEpoch;
    _busy = true;
    _notify();
    try {
      await publisher.stop();
      _phase = StudioPhase.idle;
      _started = null;
      if (stopCloudOutput &&
          _settings.topology == StudioTopology.cloud &&
          _settings.cloudStreamId.isNotEmpty) {
        await _cloudClient.request(
          'POST',
          '/v1/streams/$_streamId/stop',
          <String, Object?>{},
        );
      }
      _phase = StudioPhase.idle;
      _cloudLive = false;
      _started = null;
    } catch (_) {
      _error =
          'Local capture stopped. Could not confirm the cloud output stopped.';
    } finally {
      if (epoch == _sessionEpoch) _busy = false;
      _notify();
    }
  }

  Future<void> connectCloud({
    required String baseUrl,
    required String accessToken,
    required String streamName,
    required String deviceName,
    String streamId = '',
    bool registerPublisher = true,
  }) async {
    if (broadcasting) {
      throw StateError('Stop publishing before changing cloud registration.');
    }
    final client = CloudStudioClient(baseUrl: baseUrl, token: accessToken);
    final stream = streamId.isEmpty
        ? await client.createStream(streamName)
        : await client.request(
            'GET',
            '/v1/streams/${CloudStudioClient.safeId(streamId)}',
          );
    final id = stream['id']! as String;
    final device = registerPublisher
        ? await client.registerDevice(id, deviceName)
        : <String, Object?>{};
    final deviceId = device['id'] as String? ?? '';
    final updatedScenes = _settings.scenes
        .map(
          (scene) =>
              scene.sourceIds.isEmpty &&
                  deviceId.isNotEmpty &&
                  scene.layout != StudioLayout.split &&
                  scene.layout != StudioLayout.pictureInPicture
              ? scene.copyWith(sourceIds: <String>[deviceId])
              : scene,
        )
        .toList();
    await saveSettings(
      _settings.copyWith(
        topology: StudioTopology.cloud,
        activeSceneId: _settings.activeScene.layout == StudioLayout.portrait
            ? 'main'
            : _settings.activeSceneId,
        cloudBaseUrl: baseUrl,
        cloudOwnerToken: accessToken,
        cloudStreamId: id,
        cloudDeviceId: deviceId,
        cloudDeviceToken: device['token'] as String? ?? '',
        cloudIngestUrl: device['ingest_url'] as String? ?? '',
        scenes: updatedScenes,
      ),
    );
    await refreshCloud();
  }

  Future<Map<String, Object?>> analyzeClip(
    Uint8List bytes,
    String mimeType, {
    required bool consented,
  }) => _cloudClient.analyzeClip(
    _streamId,
    bytes,
    mimeType,
    consented: consented,
  );

  Future<void> startCloudOutput() async {
    if (_busy) {
      throw StateError('Another broadcast operation is still in progress.');
    }
    final epoch = ++_sessionEpoch;
    _busy = true;
    _notify();
    try {
      if (_settings.topology != StudioTopology.cloud ||
          _settings.cloudStreamId.isEmpty) {
        throw StateError('Connect a cloud studio first.');
      }
      for (final destination in _settings.activeDestinations) {
        destination.publishUri(allowInsecure: false);
      }
      if (_settings.activeDestinations.isNotEmpty) {
        await _cloudClient.request(
          'PUT',
          '/v1/streams/$_streamId/destinations',
          <String, Object?>{
            'destinations': _settings.activeDestinations
                .map((d) => d.toCloudJson())
                .toList(),
          },
        );
      }
      await _pushScene();
      if (epoch != _sessionEpoch || _disposed) return;
      await _cloudClient.request(
        'POST',
        '/v1/streams/$_streamId/start',
        <String, Object?>{},
      );
      if (epoch != _sessionEpoch || _disposed) {
        await _cloudClient.request(
          'POST',
          '/v1/streams/$_streamId/stop',
          <String, Object?>{},
        );
        return;
      }
      await refreshCloud();
    } finally {
      if (epoch == _sessionEpoch) _busy = false;
      _notify();
    }
  }

  CloudStudioClient get _cloudClient => CloudStudioClient(
    baseUrl: _settings.cloudBaseUrl,
    token: _settings.cloudOwnerToken,
  );
  String get _streamId => CloudStudioClient.safeId(_settings.cloudStreamId);
  Future<void> _pushScene() async {
    final scene = _settings.activeScene;
    if (scene.layout == StudioLayout.portrait) {
      throw const FormatException(
        'Cloud program output is landscape. Choose Single, Split, Grid, or Selfie inset.',
      );
    }
    if (!scene.complete) {
      throw const FormatException(
        'Choose the required source feeds before applying this scene.',
      );
    }
    final sources = scene.sourceIds.take(scene.sourceLimit).toList();
    await _cloudClient
        .request('PUT', '/v1/streams/$_streamId/scene', <String, Object?>{
          'layout': scene.cloudLayout,
          'latency': _settings.latency == StudioLatency.ultraLive
              ? 'ultra_live'
              : 'balanced',
          'sources': sources,
          if (scene.layout == StudioLayout.pictureInPicture)
            'inset': scene.inset.toJson(),
          'audio_source': _settings.muted || sources.isEmpty
              ? null
              : sources.first,
          'audio_gain_db': _settings.gainDb,
        });
  }

  Future<void> refreshCloud() async {
    if (_refreshing ||
        _disposed ||
        _settings.cloudStreamId.isEmpty ||
        _settings.cloudOwnerToken.isEmpty) {
      return;
    }
    _refreshing = true;
    final origin = _settings.cloudBaseUrl;
    final streamId = _settings.cloudStreamId;
    final token = _settings.cloudOwnerToken;
    bool current() =>
        !_disposed &&
        origin == _settings.cloudBaseUrl &&
        streamId == _settings.cloudStreamId &&
        token == _settings.cloudOwnerToken;
    try {
      final result = await _cloudClient.request(
        'GET',
        '/v1/streams/$_streamId',
      );
      if (!current()) return;
      final devices = result['devices'];
      final media = result['media'];
      final mediaFeeds = media is Map && media['feeds'] is List
          ? (media['feeds'] as List).whereType<Map<Object?, Object?>>().toList()
          : <Map<Object?, Object?>>[];
      if (devices is List) {
        _feeds = devices
            .whereType<Map<Object?, Object?>>()
            .where((d) => d['role'] == 'publisher')
            .take(5)
            .map((d) {
              final state = mediaFeeds
                  .where((f) => f['id'] == d['id'])
                  .toList();
              return StudioFeed(
                id: d['id'] as String? ?? '',
                name: d['name'] as String? ?? 'Device',
                connected: state.isNotEmpty && state.first['connected'] == true,
              );
            })
            .toList();
      }
      _cloudLive = media is Map && media['live'] == true;
      _notify();
    } catch (_) {
      if (current()) {
        _cloudLive = false;
        _notify();
      }
    } finally {
      _refreshing = false;
    }
  }

  void _onProgress({
    required int bytes,
    required bool sending,
    double? rmsDb,
    double? peakDb,
    int? droppedFrames,
  }) {
    if (_disposed) return;
    _bytes = bytes;
    if (sending && publisher.running) _phase = StudioPhase.sending;
    if (rmsDb != null) _rmsDb = rmsDb;
    if (peakDb != null) _peakDb = peakDb;
    final now = DateTime.now();
    if (_lastProgressNotify != null &&
        now.difference(_lastProgressNotify!) <
            const Duration(milliseconds: 250)) {
      return;
    }
    _lastProgressNotify = now;
    if (_settings.monitorEnabled && rmsDb != null) {
      _health = monitor.observe(
        StudioTelemetry(
          at: DateTime.now(),
          rmsDb: _rmsDb,
          peakDb: _peakDb,
          droppedFrames: droppedFrames ?? 0,
          muted: _settings.muted,
        ),
        gainDb: _settings.gainDb,
        autoGainEnabled: false,
      );
    }
    _notify();
  }

  void clearError() {
    _error = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> suspendCapture() async {
    ++_sessionEpoch;
    await publisher.stop();
    await camera.release();
    _phase = StudioPhase.idle;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_sessionEpoch;
    _telemetryTimer?.cancel();
    _cloudTimer?.cancel();
    unawaited(_batterySubscription?.cancel());
    unawaited(publisher.stop());
    camera.removeListener(_notify);
    camera.dispose();
    _settings = StudioSettings();
    _feeds = <StudioFeed>[];
    _chatText = '';
    super.dispose();
  }
}
