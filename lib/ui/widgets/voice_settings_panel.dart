import 'dart:async';

import 'package:flutter/material.dart';

import '../../speech/chat_speech_service.dart';
import '../../state/app_controller.dart';

final class VoiceSettingsPanel extends StatefulWidget {
  const VoiceSettingsPanel({super.key, required this.controller});
  final AppController controller;
  @override
  State<VoiceSettingsPanel> createState() => _VoiceSettingsPanelState();
}

final class _VoiceSettingsPanelState extends State<VoiceSettingsPanel> {
  late SpeechSettings _draft;
  bool _saving = false;
  bool _stoppingMicrophone = false;
  int _operation = 0;
  int _microphoneIntent = 0;

  @override
  void initState() {
    super.initState();
    _draft = widget.controller.speechSettings;
    unawaited(widget.controller.speech.refreshVoices());
  }

  @override
  void didUpdateWidget(covariant VoiceSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    _operation++;
    _microphoneIntent++;
    _saving = false;
    _stoppingMicrophone = false;
    _draft = widget.controller.speechSettings;
    unawaited(widget.controller.speech.refreshVoices());
  }

  bool _isCurrent(AppController controller, int operation) =>
      mounted &&
      identical(controller, widget.controller) &&
      operation == _operation;

  void _showError() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Voice settings could not be applied. Check the unlocked vault and microphone permission.',
        ),
      ),
    );
  }

  Future<void> _save({
    bool preview = false,
    bool startMicrophone = false,
  }) async {
    if (_saving) return;
    final controller = widget.controller;
    final settings = _draft;
    final operation = ++_operation;
    final microphoneIntent = _microphoneIntent;
    setState(() => _saving = true);
    try {
      await controller.updateSpeechSettings(settings);
      if (!_isCurrent(controller, operation)) return;
      final applied = controller.speechSettings;
      if (startMicrophone &&
          microphoneIntent == _microphoneIntent &&
          controller.unlocked &&
          applied.enabled &&
          applied.pauseForSpeech) {
        await controller.setSpeechListening(true);
      }
      if (!_isCurrent(controller, operation)) return;
      if (preview && controller.unlocked && controller.speech.enabled) {
        controller.speech.previewVoice();
      }
    } catch (_) {
      if (_isCurrent(controller, operation)) _showError();
    } finally {
      if (_isCurrent(controller, operation)) {
        setState(() {
          _draft = controller.speechSettings;
          _saving = false;
        });
      }
    }
  }

  Future<void> _stopMicrophone() async {
    if (_stoppingMicrophone) return;
    final controller = widget.controller;
    final intent = ++_microphoneIntent;
    setState(() => _stoppingMicrophone = true);
    try {
      await controller.setSpeechListening(false);
    } catch (_) {
      if (mounted &&
          identical(controller, widget.controller) &&
          intent == _microphoneIntent) {
        _showError();
      }
    } finally {
      if (mounted &&
          identical(controller, widget.controller) &&
          intent == _microphoneIntent) {
        setState(() => _stoppingMicrophone = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 20),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: ListenableBuilder(
        listenable: widget.controller.speechRevision,
        builder: (context, _) {
          final service = widget.controller.speech;
          final voices = {
            for (final v in service.voices) '${v.name}|${v.locale}': v,
          };
          final selected = _draft.voiceName.isEmpty
              ? ''
              : '${_draft.voiceName}|${_draft.language}';
          final microphoneActive =
              service.listening || service.startingMicrophone;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Chat voice and speech gate',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(service.status),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Read incoming chat aloud'),
                subtitle: const Text(
                  'Installed system voices; enhanced voice quality depends on your OS. Linux uses eSpeak NG.',
                ),
                value: _draft.enabled,
                onChanged: _saving
                    ? null
                    : (v) =>
                          setState(() => _draft = _draft.copyWith(enabled: v)),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey(selected),
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Voice'),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('System default'),
                  ),
                  if (selected.isNotEmpty && !voices.containsKey(selected))
                    DropdownMenuItem(
                      value: selected,
                      enabled: false,
                      child: Text(
                        '${_draft.voiceName} · ${_draft.language} (unavailable)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  for (final entry in voices.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(
                        '${entry.value.name} · ${entry.value.locale} ${entry.value.quality}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                        final voice = voices[v];
                        _draft = _draft.copyWith(
                          voiceName: voice?.name ?? '',
                          language: voice?.locale,
                        );
                      }),
              ),
              _slider(
                'Rate',
                _draft.rate,
                .1,
                1,
                (v) => _draft = _draft.copyWith(rate: v),
              ),
              _slider(
                'Pitch',
                _draft.pitch,
                .5,
                2,
                (v) => _draft = _draft.copyWith(pitch: v),
              ),
              _slider(
                'Volume',
                _draft.volume,
                0,
                1,
                (v) => _draft = _draft.copyWith(volume: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Read username once per group'),
                value: _draft.readUsernames,
                onChanged: _saving
                    ? null
                    : (v) => setState(
                        () => _draft = _draft.copyWith(readUsernames: v),
                      ),
              ),
              _slider(
                'Group consecutive messages: ${(_draft.groupWindowMilliseconds / 1000).toStringAsFixed(1)} seconds',
                _draft.groupWindowMilliseconds.toDouble(),
                0,
                5000,
                (v) => _draft = _draft.copyWith(
                  groupWindowMilliseconds: v.round(),
                ),
              ),
              const Text(
                'A different speaker closes the group. A hard waiting limit prevents busy chat from postponing a group indefinitely.',
              ),
              _slider(
                'Queue limit: ${_draft.maxQueue}',
                _draft.maxQueue.toDouble(),
                1,
                100,
                (v) => _draft = _draft.copyWith(maxQueue: v.round()),
              ),
              _slider(
                'Expire after ${_draft.maxAgeSeconds} seconds',
                _draft.maxAgeSeconds.toDouble(),
                10,
                600,
                (v) => _draft = _draft.copyWith(maxAgeSeconds: v.round()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Pause TTS for microphone activity'),
                value: _draft.pauseForSpeech,
                subtitle: const Text(
                  'Opt-in acoustic activity detector. Noise and speaker echo can also pause it; headphones work best. This is not a trained human speech classifier.',
                ),
                onChanged: _saving
                    ? null
                    : (v) => setState(
                        () => _draft = _draft.copyWith(pauseForSpeech: v),
                      ),
              ),
              _slider(
                'Resume after ${_draft.quietMilliseconds} ms quiet',
                _draft.quietMilliseconds.toDouble(),
                300,
                5000,
                (v) => _draft = _draft.copyWith(quietMilliseconds: v.round()),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _saving ? null : () => _save(),
                    child: const Text('Apply voice settings'),
                  ),
                  OutlinedButton(
                    onPressed: _saving || !_draft.enabled
                        ? null
                        : () => _save(preview: true),
                    child: const Text('Preview voice'),
                  ),
                  OutlinedButton(
                    onPressed: microphoneActive
                        ? _stoppingMicrophone
                              ? null
                              : _stopMicrophone
                        : _saving ||
                              _stoppingMicrophone ||
                              !_draft.pauseForSpeech ||
                              !_draft.enabled
                        ? null
                        : () => _save(startMicrophone: true),
                    child: Text(
                      microphoneActive
                          ? 'Stop microphone gate'
                          : 'Start microphone gate',
                    ),
                  ),
                  TextButton(
                    onPressed: service.clear,
                    child: const Text('Clear queue'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'The microphone gate starts only for this session and stops when the vault locks. Samples stay on this device. Cloudflare Clef monitoring is a separate explicit upload in the studio.',
              ),
            ],
          );
        },
      ),
    ),
  );
  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    void Function(double) update,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 10),
      Text(label),
      Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        onChanged: _saving ? null : (v) => setState(() => update(v)),
      ),
    ],
  );

  @override
  void dispose() {
    _operation++;
    _microphoneIntent++;
    super.dispose();
  }
}
