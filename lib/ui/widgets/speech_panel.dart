import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../settings_sheet.dart';
import 'glass_panel.dart';

final class SpeechPanel extends StatelessWidget {
  const SpeechPanel({
    super.key,
    required this.controller,
    required this.onStudio,
    required this.onRemote,
  });
  final AppController controller;
  final VoidCallback onStudio, onRemote;
  @override
  Widget build(BuildContext context) => GlassPanel(
    child: ListenableBuilder(
      listenable: controller.speechRevision,
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.spatial_audio_off_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Chat voice & studio',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Voice settings',
                  onPressed: () => showSettingsSheet(context, controller),
                  icon: const Icon(Icons.tune),
                ),
              ],
            ),
            Text(controller.speech.status),
            const SizedBox(height: 8),
            Text(
              '${controller.speech.queuedCount} groups queued · ${controller.speech.droppedCount} expired or skipped',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (controller.speech.listening ||
                controller.speech.startingMicrophone)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(Icons.mic, size: 18),
                    Text(
                      controller.speech.startingMicrophone
                          ? 'Starting microphone gate'
                          : 'Microphone gate active',
                    ),
                    TextButton(
                      onPressed: () => controller.setSpeechListening(false),
                      child: const Text('Stop microphone'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: onStudio,
                  icon: const Icon(Icons.videocam),
                  label: const Text('Streaming mode'),
                ),
                OutlinedButton.icon(
                  onPressed: onRemote,
                  icon: const Icon(Icons.phonelink_lock),
                  label: const Text('Remote control'),
                ),
                TextButton(
                  onPressed: controller.speech.clear,
                  child: const Text('Clear TTS queue'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
