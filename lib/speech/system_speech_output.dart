import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';

import 'speech_settings.dart';
import 'tts_queue.dart';

/// Uses installed OS voices. Linux uses an owned eSpeak NG process so an
/// interruption stops only this app's audio. No remote voice API key is used.
final class SystemSpeechOutput implements SpeechOutput {
  FlutterTts? _native;
  Process? _linuxProcess;
  SpeechSettings _settings = const SpeechSettings();
  bool _closed = false;
  int _generation = 0;
  Future<Process>? _linuxStarting;

  FlutterTts get _tts => _native ??= FlutterTts();

  @override
  Future<void> configure(SpeechSettings settings) async {
    if (_closed) throw StateError('Speech output closed');
    _settings = settings;
    if (Platform.isLinux) {
      // The capability check never includes chat content.
      final probe = await Process.run('espeak-ng', <String>[
        '--version',
      ], runInShell: false).timeout(const Duration(seconds: 3));
      if (probe.exitCode != 0) throw StateError('eSpeak NG unavailable');
      return;
    }
    await _tts.awaitSpeakCompletion(true);
    if (Platform.isIOS) {
      await _tts.setSharedInstance(true);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playAndRecord,
        <IosTextToSpeechAudioCategoryOptions>[
          IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
          IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        ],
        IosTextToSpeechAudioMode.voiceChat,
      );
    }
    await _tts.setLanguage(settings.language);
    final available = await voices();
    final matches = available.where(
      (voice) =>
          voice.locale == settings.language &&
          (settings.voiceName.isEmpty || voice.name == settings.voiceName),
    );
    if (settings.voiceName.isNotEmpty && matches.isEmpty) {
      throw StateError('Requested local voice is not installed');
    }
    // Avoid silently selecting a network-required Android default voice.
    if (matches.isNotEmpty) {
      final voice = matches.first;
      await _tts.setVoice(<String, String>{
        'name': voice.name,
        'locale': voice.locale,
      });
    } else if (Platform.isAndroid) {
      throw StateError('Install a local voice for this language first');
    }
    await _tts.setSpeechRate(settings.rate);
    await _tts.setPitch(settings.pitch);
    await _tts.setVolume(settings.volume);
  }

  @override
  Future<List<SpeechVoice>> voices() async {
    if (Platform.isLinux) {
      return const <SpeechVoice>[
        SpeechVoice(
          name: 'eSpeak NG default',
          locale: 'en-US',
          quality: 'Local fallback',
        ),
      ];
    }
    final raw = await _tts.getVoices;
    if (raw is! List) return const <SpeechVoice>[];
    final result = <SpeechVoice>[];
    for (final item in raw) {
      if (item is! Map ||
          item['name'] is! String ||
          item['locale'] is! String) {
        continue;
      }
      final required = item['network_required'];
      if (required == true || required == 1 || required == 'true') continue;
      result.add(
        SpeechVoice(
          name: item['name'] as String,
          locale: item['locale'] as String,
          quality: item['quality']?.toString() ?? '',
        ),
      );
      if (result.length >= 500) break;
    }
    result.sort((a, b) {
      final locale = a.locale.compareTo(b.locale);
      return locale != 0 ? locale : b.quality.compareTo(a.quality);
    });
    return result;
  }

  @override
  Future<void> speak(String text) async {
    if (_closed) return;
    if (!Platform.isLinux) {
      final result = await _tts.speak(text);
      if (result == 0) throw StateError('Speech engine declined utterance');
      return;
    }
    final generation = _generation;
    final starting = Process.start('espeak-ng', <String>[
      '-s',
      (80 + _settings.rate * 220).round().toString(),
      '-p',
      ((_settings.pitch - 0.5) / 1.5 * 99).round().toString(),
      '-a',
      (_settings.volume * 200).round().toString(),
      '-v',
      _settings.language.toLowerCase(),
      '--stdin',
    ], runInShell: false);
    _linuxStarting = starting;
    late final Process process;
    try {
      process = await starting;
    } finally {
      if (identical(_linuxStarting, starting)) _linuxStarting = null;
    }
    _linuxProcess = process;
    // Drain without logging chat, paths, or local engine diagnostics.
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    if (_closed || generation != _generation) {
      process.kill();
    } else {
      process.stdin.writeln(text);
      await process.stdin.close();
    }
    final exitCode = await process.exitCode;
    if (identical(_linuxProcess, process)) _linuxProcess = null;
    if (exitCode != 0 && generation == _generation && !_closed) {
      throw StateError('eSpeak NG failed');
    }
  }

  @override
  Future<void> stop() async {
    _generation++;
    if (Platform.isLinux) {
      final process = _linuxProcess ?? await _linuxStarting;
      if (process != null) {
        // Terminate only the synthesize/playback process owned by this app.
        process.kill(ProcessSignal.sigint);
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () {
            process.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
      }
      _linuxProcess = null;
      return;
    }
    await _native?.stop();
  }

  @override
  Future<void> close() async {
    _closed = true;
    await stop();
  }
}
