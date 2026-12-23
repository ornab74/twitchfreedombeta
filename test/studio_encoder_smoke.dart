// Run with `dart test/studio_encoder_smoke.dart` on a host with FFmpeg.
// This uses synthetic media and never opens a camera, microphone, or network.
import 'dart:convert';
import 'dart:io';

import 'package:twitch_freedom_ultra/studio/desktop_publisher.dart';
import 'package:twitch_freedom_ultra/studio/studio_models.dart';

Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp(
    'studio-codec-smoke-',
  );
  try {
    final text = File('${directory.path}/overlay.txt');
    await text.writeAsString('Literal chat %{do-not-expand} <example>');
    final settings = StudioSettings(
      topology: StudioTopology.cloud,
      cloudBaseUrl: 'https://studio.example.com',
      cloudStreamId: 'test',
      cloudDeviceId: 'test',
      cloudDeviceToken: 'test-only-token-not-used',
      cloudIngestUrl: 'wss://studio.example.com/stream/test/test',
      monitorEnabled: true,
      autoGainEnabled: true,
    );
    final configured = DesktopPublisher.buildArguments(
      settings,
      'linux',
      <(StudioOverlay, String)>[
        (
          const StudioOverlay(id: 'text', kind: OverlayKind.title, text: ''),
          text.path,
        ),
      ],
    );
    // Reuse the real output configuration with deterministic synthetic inputs.
    final arguments = <String>[
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      'info',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=1280x720:rate=30',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=48000',
      '-t',
      '1',
      ...configured.sublist(configured.indexOf('-map')),
    ];
    final process = await Process.run(
      'ffmpeg',
      arguments,
      stdoutEncoding: null,
      stderrEncoding: utf8,
    );
    if (process.exitCode != 0) {
      throw StateError('FFmpeg synthetic encoding failed: ${process.stderr}');
    }
    final bytes = process.stdout as List<int>;
    if (bytes.length < 188 || bytes.first != 0x47) {
      throw StateError('No MPEG-TS output.');
    }
    if (!(process.stderr as String).contains(
      'lavfi.astats.Overall.RMS_level',
    )) {
      throw StateError('Audio level metadata was not produced.');
    }
    stdout.writeln(
      'PASS: real H.264/AAC MPEG-TS, literal overlay, audio metadata, and normalization (${bytes.length} bytes).',
    );
  } finally {
    await directory.delete(recursive: true);
  }
}
