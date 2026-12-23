import 'dart:io';

import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import 'theme.dart';
import 'widgets/glass_panel.dart';

Future<void> showHelpSheet(BuildContext context, AppController controller) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => HelpSheet(controller: controller),
    );

final class HelpSheet extends StatelessWidget {
  const HelpSheet({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final sections = <({IconData icon, String title, String body})>[
      (
        icon: Icons.lock_outline,
        title: 'Your encrypted workspace',
        body:
            'Create a strong vault password. Twitch tokens, destinations, settings, and chat records are encrypted locally. Camera and microphone permissions are requested only when you start a feature that uses them. Locking the vault stops playback, chat, and speech.',
      ),
      (
        icon: Icons.live_tv,
        title: 'Viewing',
        body:
            'Add a Twitch channel name or HTTPS Twitch URL. Choose video or audio only, select a quality, and press Play. Authorize your Twitch account in Settings for account and chat features. Sending a message always requires an explicit action.',
      ),
      (
        icon: Icons.record_voice_over,
        title: 'Chat voices',
        body:
            'Enable chat speech in Settings, choose an installed system voice, and adjust rate, pitch, and volume. The queue has a hard capacity, drops stale messages, and skips duplicates and remote-control envelopes. Voice availability and quality depend on your operating system.',
      ),
      (
        icon: Icons.mic,
        title: 'Pause while you speak',
        body:
            'Enable the microphone gate and explicitly start listening. Chat waits during detected microphone activity and resumes after the quiet interval. This version uses an acoustic activity detector, not a trained human-speech model. Music and loudspeakers can trigger it; use headphones. Microphone samples are processed in memory and are not saved or uploaded by the gate. An interrupted short phrase may repeat.',
      ),
      (
        icon: Icons.dashboard_customize,
        title: 'Studio and scenes',
        body:
            'Use Studio for capture, output configuration, layouts, overlays, and stream management. Capability status identifies what the current platform can run. Keep private output keys in the vault. Local mode permits at most two outputs; cloud mode uses the optional relay deployment.',
      ),
      (
        icon: Icons.admin_panel_settings,
        title: 'Remote control',
        body:
            'A chat moderator badge alone is not device pairing. Remote-control actions need the configured account authorization and paired device credentials. Keep Twitch chat commands separate from output keys. Revoking a paired device removes its authority.',
      ),
      (
        icon: Icons.cloud_outlined,
        title: 'Optional cloud deployment',
        body:
            'The repository includes deployment configuration for an authenticated relay and media worker. An operator must configure the domain, tunnel, secrets, output accounts, and service permissions before use. Cloud mode sends the selected media to that relay; local mode does not require it.',
      ),
      (
        icon: Icons.computer,
        title: 'This device',
        body: Platform.isLinux
            ? 'Linux playback uses the existing Media Kit integration. Local speech needs eSpeak NG. Microphone monitoring needs PulseAudio or PipeWire plus parecord, pactl, and FFmpeg. Install system voices and test device routing before going live.'
            : 'Install your preferred system voices in the operating system settings. Camera, microphone, publishing, and background capture availability differ between operating systems. Check the capability status and run a private device test before going live.',
      ),
    ];
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: Material(
          color: freedomTokens(context).canvas,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.help_outline),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Help & privacy',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close help',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(20),
                  itemCount: sections.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, index) {
                    final section = sections[index];
                    return GlassPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(
                                section.icon,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  section.title,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            section.body,
                            style: const TextStyle(height: 1.5),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
