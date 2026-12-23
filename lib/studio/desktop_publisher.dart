import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'studio_models.dart';

typedef PublisherProgress =
    void Function({
      required int bytes,
      required bool sending,
      double? rmsDb,
      double? peakDb,
      int? droppedFrames,
    });

/// FFmpeg owns codecs. The app never interpolates user values into a shell.
/// Cloud messages are ACK-gated: at most one 64 KiB chunk is in flight.
final class DesktopPublisher {
  DesktopPublisher({required this.onProgress, required this.onStopped});
  final PublisherProgress onProgress;
  final void Function(String? message) onStopped;
  Process? _process;
  WebSocket? _socket;
  HttpClient? _handshakeClient;
  StreamSubscription<Object?>? _socketEvents;
  StreamSubscription<String>? _progress;
  Completer<int>? _ack;
  Completer<void>? _ready;
  Directory? _overlayDirectory;
  final List<File> _chatFiles = <File>[];
  Timer? _chatWriteTimer;
  Future<void> _overlayWrite = Future<void>.value();
  String _latestChat = '';
  int _generation = 0;
  int _bytes = 0;
  bool _stopping = false;
  bool _starting = false;
  bool _hasOutputProgress = false;
  bool get available =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;
  bool get running => _process != null;

  Future<void> start(StudioSettings settings, {String chatText = ''}) async {
    if (!available) {
      throw UnsupportedError(
        'Mobile native broadcast encoder is not installed.',
      );
    }
    if (_process != null || _starting) {
      throw StateError('Output already running or connecting.');
    }
    settings.validateForPublish();
    _starting = true;
    final generation = ++_generation;
    _stopping = false;
    _bytes = 0;
    _hasOutputProgress = false;
    final ready = settings.topology == StudioTopology.cloud
        ? Completer<void>()
        : null;
    ready?.future.ignore();
    _ready = ready;
    try {
      final overlayFiles = await _writeOverlayFiles(settings, chatText);
      if (settings.topology == StudioTopology.cloud) {
        final ingestUri = Uri.parse(settings.cloudIngestUrl);
        final handshake = _NoRedirectHandshakeClient();
        _handshakeClient = handshake;
        final socket = await WebSocket.connect(
          ingestUri
              .replace(port: ingestUri.hasPort ? ingestUri.port : 443)
              .toString(),
          headers: <String, String>{
            'Authorization': 'Bearer ${settings.cloudDeviceToken}',
          },
          compression: CompressionOptions.compressionOff,
          customClient: handshake,
        ).timeout(const Duration(seconds: 12));
        if (_stopping || generation != _generation) {
          await socket.close();
          return;
        }
        _socket = socket;
        socket.pingInterval = const Duration(seconds: 15);
        _socketEvents = socket.listen(
          (Object? event) {
            if (event is! String || event.length > 8192) return;
            try {
              final data = jsonDecode(event);
              if (data is Map &&
                  data['ack'] is int &&
                  _ack != null &&
                  !_ack!.isCompleted) {
                _ack!.complete(data['ack'] as int);
              }
            } on FormatException {
              /* Non-ACK status messages are ignored. */
            }
          },
          onError: (Object _) {
            _failAck();
          },
          onDone: _failAck,
        );
      }
      final arguments = buildArguments(
        settings,
        Platform.operatingSystem,
        overlayFiles,
      );
      final process = await Process.start(
        'ffmpeg',
        arguments,
        runInShell: false,
      );
      if (_stopping || generation != _generation) {
        process.kill();
        return;
      }
      _process = process;
      _progress = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (_stopping || generation != _generation || line.length > 4096) {
              return;
            }
            if (line.startsWith('out_time_us=')) {
              final micros =
                  int.tryParse(line.substring('out_time_us='.length)) ?? 0;
              _hasOutputProgress = micros > 0;
              onProgress(bytes: _bytes, sending: _hasOutputProgress);
            } else if (line.contains('lavfi.astats.Overall.RMS_level=')) {
              final value = _parseDb(line.split('=').last);
              if (value != null) {
                onProgress(
                  bytes: _bytes,
                  sending: _hasOutputProgress,
                  rmsDb: value,
                );
              }
            } else if (line.contains('lavfi.astats.Overall.Peak_level=')) {
              final value = _parseDb(line.split('=').last);
              if (value != null) {
                onProgress(
                  bytes: _bytes,
                  sending: _hasOutputProgress,
                  peakDb: value,
                );
              }
            } else if (line.startsWith('drop_frames=')) {
              onProgress(
                bytes: _bytes,
                sending: _hasOutputProgress,
                droppedFrames: int.tryParse(
                  line.substring('drop_frames='.length),
                ),
              );
            }
            // Never retain FFmpeg diagnostics: they may include a destination key.
          });
      if (settings.topology == StudioTopology.cloud) {
        unawaited(_pump(process, generation));
        await ready!.future.timeout(const Duration(seconds: 15));
      } else {
        unawaited(process.stdout.drain<void>());
      }
      unawaited(
        process.exitCode.then((code) async {
          if (_stopping || generation != _generation) return;
          await stop();
          onStopped(
            code == 0
                ? null
                : 'Broadcast encoder stopped. Check capture devices, endpoint, and installed codecs.',
          );
        }),
      );
    } catch (_) {
      await stop();
      rethrow;
    } finally {
      if (generation != _generation && _process == null) await stop();
      _starting = false;
    }
  }

  Future<void> _pump(Process process, int generation) async {
    try {
      await for (final data in process.stdout) {
        if (_stopping || generation != _generation) return;
        for (var offset = 0; offset < data.length; offset += 65536) {
          final chunk = Uint8List.fromList(
            data.sublist(
              offset,
              (offset + 65536).clamp(0, data.length).toInt(),
            ),
          );
          final ack = Completer<int>();
          _ack = ack;
          final socket = _socket;
          if (socket == null || socket.readyState != WebSocket.open) {
            throw const SocketException('Ingest disconnected.');
          }
          socket.add(chunk);
          final received = await ack.future.timeout(const Duration(seconds: 3));
          if (received != chunk.length) {
            throw const FormatException('Invalid ingest acknowledgement.');
          }
          _ack = null;
          _bytes += chunk.length;
          if (_ready != null && !_ready!.isCompleted) _ready!.complete();
          onProgress(bytes: _bytes, sending: true);
        }
      }
    } catch (_) {
      if (_stopping || generation != _generation) return;
      await stop();
      onStopped(
        'Ingest connection stopped: no timely acknowledgement. Restart after checking the connection.',
      );
    }
  }

  static double? _parseDb(String value) =>
      value == '-inf' ? -120 : double.tryParse(value);

  void _failAck() {
    if (_ack != null && !_ack!.isCompleted) {
      _ack!.completeError(const SocketException('Ingest closed.'));
    }
  }

  Future<void> stop() async {
    _stopping = true;
    _chatWriteTimer?.cancel();
    if (_ready != null && !_ready!.isCompleted) {
      _ready!.completeError(
        StateError('Publishing stopped before ingest became ready.'),
      );
    }
    _ready = null;
    ++_generation;
    final process = _process;
    _process = null;
    _failAck();
    _ack = null;
    await _progress?.cancel();
    _progress = null;
    await _socketEvents?.cancel();
    _socketEvents = null;
    await _socket?.close(WebSocketStatus.normalClosure);
    _socket = null;
    _handshakeClient?.close(force: true);
    _handshakeClient = null;
    if (process != null) {
      process.kill(ProcessSignal.sigterm);
      try {
        await process.exitCode.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
      }
    }
    final directory = _overlayDirectory;
    _overlayDirectory = null;
    await _overlayWrite;
    _chatFiles.clear();
    _latestChat = '';
    if (directory != null && await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }

  Future<List<(StudioOverlay, String)>> _writeOverlayFiles(
    StudioSettings settings,
    String chatText,
  ) async {
    final directory = await Directory.systemTemp.createTemp(
      'twitch-freedom-overlays-',
    );
    _overlayDirectory = directory;
    _chatFiles.clear();
    if (!Platform.isWindows) {
      final permissions = await Process.run('chmod', <String>[
        '700',
        directory.path,
      ]);
      if (permissions.exitCode != 0) {
        throw StateError('Cannot secure overlay scratch directory.');
      }
    }
    final result = <(StudioOverlay, String)>[];
    for (final overlay in settings.activeScene.overlays.where(
      (o) => o.enabled,
    )) {
      final text = overlay.kind == OverlayKind.chat ? chatText : overlay.text;
      if (text.isEmpty && overlay.kind != OverlayKind.chat) continue;
      final file = File('${directory.path}/overlay-${result.length}.txt');
      await file.writeAsString(
        text.isEmpty ? ' ' : String.fromCharCodes(text.runes.take(400)),
        flush: true,
      );
      result.add((overlay, file.path));
      if (overlay.kind == OverlayKind.chat) _chatFiles.add(file);
    }
    return result;
  }

  /// Atomic textfile replacement keeps chat live without restarting codecs.
  /// FFmpeg expansion stays disabled, including for strings resembling code.
  void updateChat(String text) {
    _latestChat = String.fromCharCodes(text.runes.take(400));
    _chatWriteTimer?.cancel();
    if (_stopping || _chatFiles.isEmpty) return;
    _chatWriteTimer = Timer(const Duration(milliseconds: 250), () {
      _overlayWrite = _overlayWrite
          .then((_) async {
            if (_stopping) return;
            final value = _latestChat.isEmpty ? ' ' : _latestChat;
            for (final file in List<File>.of(_chatFiles)) {
              final replacement = File('${file.path}.next');
              await replacement.writeAsString(value, flush: true);
              await replacement.rename(file.path);
            }
          })
          .catchError((Object _) {
            /* Keep the last rendered overlay on a transient file error. */
          });
    });
  }

  /// Pure argument builder, tested independently from any device or network.
  static List<String> buildArguments(
    StudioSettings settings,
    String platform, [
    List<(StudioOverlay, String)> overlays = const <(StudioOverlay, String)>[],
  ]) {
    settings.validateForPublish();
    final policy = BufferPolicy.forLatency(settings.latency);
    final source = settings.capture;
    final args = <String>[
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      settings.monitorEnabled ? 'info' : 'error',
      '-stats_period',
      '0.5',
      '-progress',
      'pipe:2',
    ];
    final queue = settings.latency == StudioLatency.ultraLive ? 32 : 128;
    var audioMap = '0:a:0';
    if (platform == 'linux') {
      if (!RegExp(r'^/dev/video[0-9]{1,3}$').hasMatch(source.linuxDevice)) {
        throw const FormatException('Select a /dev/videoN camera device.');
      }
      args.addAll(<String>[
        '-thread_queue_size',
        '$queue',
        '-rtbufsize',
        '${policy.maximumBytes}',
        '-f',
        'v4l2',
        '-framerate',
        '30',
        '-video_size',
        '1280x720',
        '-i',
        source.linuxDevice,
        '-thread_queue_size',
        '$queue',
        '-f',
        'pulse',
        '-i',
        'default',
      ]);
      audioMap = '1:a:0';
    } else if (platform == 'macos') {
      args.addAll(<String>[
        '-thread_queue_size',
        '$queue',
        '-f',
        'avfoundation',
        '-framerate',
        '30',
        '-video_size',
        '1280x720',
        '-i',
        '${source.appleCameraIndex}:${source.appleMicrophoneIndex}',
      ]);
    } else if (platform == 'windows') {
      final valid = RegExp(r'^[^\x00-\x1f"=:]{1,120}$');
      if (!valid.hasMatch(source.windowsCamera) ||
          !valid.hasMatch(source.windowsMicrophone)) {
        throw const FormatException(
          'Enter your DirectShow camera and microphone device names.',
        );
      }
      args.addAll(<String>[
        '-thread_queue_size',
        '$queue',
        '-rtbufsize',
        '${policy.maximumBytes}',
        '-f',
        'dshow',
        '-framerate',
        '30',
        '-video_size',
        '1280x720',
        '-i',
        'video=${source.windowsCamera}:audio=${source.windowsMicrophone}',
      ]);
    } else {
      throw UnsupportedError('This platform needs a native encoder adapter.');
    }
    final outputCount = settings.topology == StudioTopology.cloud
        ? 1
        : settings.activeDestinations.length;
    for (var index = 0; index < outputCount; index++) {
      final filters = <String>[];
      if (settings.activeScene.layout == StudioLayout.portrait) {
        filters.add('crop=ih*9/16:ih,scale=720:1280');
      }
      for (var i = 0; i < overlays.length; i++) {
        final (overlay, file) = overlays[i];
        final escaped = file
            .replaceAll('\\', '\\\\')
            .replaceAll(':', '\\:')
            .replaceAll("'", "\\'");
        final y = switch (overlay.kind) {
          OverlayKind.lowerThird => 'h-100',
          OverlayKind.chat => 'h-210',
          OverlayKind.status => '24',
          OverlayKind.title => '80',
        };
        // textfile + expansion=none prevents chat becoming filter expressions.
        filters.add(
          "drawtext=textfile='$escaped':reload=1:expansion=none:fontcolor=white:fontsize=24:"
          'box=1:boxcolor=black@${overlay.opacity.clamp(0.1, 1)}:boxborderw=12:x=24:y=$y',
        );
      }
      final audioFilters = <String>[];
      if (settings.monitorEnabled) {
        audioFilters.addAll(<String>[
          'astats=metadata=1:reset=50',
          'ametadata=print:key=lavfi.astats.Overall.RMS_level',
          'ametadata=print:key=lavfi.astats.Overall.Peak_level',
        ]);
      }
      audioFilters.add(
        'volume=${settings.muted ? '-120' : settings.gainDb.toStringAsFixed(1)}dB',
      );
      if (settings.autoGainEnabled && !settings.muted) {
        audioFilters.add('dynaudnorm=f=250:g=5:p=0.9:m=2:t=0.01');
      }
      audioFilters.add('alimiter=limit=0.95:level=false');
      args.addAll(<String>[
        '-map',
        '0:v:0',
        '-map',
        audioMap,
        if (filters.isNotEmpty) ...<String>['-vf', filters.join(',')],
        '-af',
        audioFilters.join(','),
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-tune',
        'zerolatency',
        '-pix_fmt',
        'yuv420p',
        '-r',
        '30',
        '-b:v',
        '${policy.videoBitrateKbps}k',
        '-maxrate',
        '${policy.videoBitrateKbps}k',
        '-bufsize',
        '${(policy.videoBitrateKbps * policy.targetMs / 1000).round()}k',
        '-g',
        '60',
        '-c:a',
        'aac',
        '-b:a',
        '128k',
        '-ar',
        '48000',
        '-max_muxing_queue_size',
        '128',
      ]);
      if (settings.topology == StudioTopology.cloud) {
        args.addAll(<String>[
          '-f',
          'mpegts',
          '-mpegts_flags',
          '+resend_headers',
          '-muxdelay',
          '0',
          '-flush_packets',
          '1',
          'pipe:1',
        ]);
      } else {
        args.addAll(<String>[
          '-rw_timeout',
          '10000000',
          '-f',
          'flv',
          '-flvflags',
          'no_duration_filesize',
          settings.activeDestinations[index]
              .publishUri(allowInsecure: settings.allowInsecureRtmp)
              .toString(),
        ]);
      }
    }
    return args;
  }
}

/// WebSocket.connect uses only openUrl on its custom HTTP client. Reject every
/// redirect so a device-scoped token cannot migrate to a different origin.
final class _NoRedirectHandshakeClient implements HttpClient {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Only an HTTPS WebSocket handshake is supported.');
}
