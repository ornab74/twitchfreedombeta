import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/speech/speech_settings.dart';
import 'package:twitch_freedom_ultra/state/app_controller.dart';
import 'package:twitch_freedom_ultra/ui/widgets/voice_settings_panel.dart';

void main() {
  Widget panel(AppController controller) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: VoiceSettingsPanel(
          key: const ValueKey('voice-settings'),
          controller: controller,
        ),
      ),
    ),
  );

  Finder readChatSwitch() =>
      find.widgetWithText(SwitchListTile, 'Read incoming chat aloud');

  testWidgets('an unavailable saved voice stays visible instead of default', (
    tester,
  ) async {
    final controller = AppController();
    addTearDown(controller.scheduler.close);
    await controller.speech.configure(
      const SpeechSettings(voiceName: 'Removed test voice'),
    );

    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();

    expect(
      find.text('Removed test voice · en-US (unavailable)'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .initialValue,
      'Removed test voice|en-US',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.scheduler.close();
  });

  testWidgets('replacing the controller resets unsaved account preferences', (
    tester,
  ) async {
    final first = AppController();
    final second = AppController();
    addTearDown(first.scheduler.close);
    addTearDown(second.scheduler.close);
    await first.speech.configure(const SpeechSettings(rate: .8));
    await second.speech.configure(const SpeechSettings(rate: .2));

    await tester.pumpWidget(panel(first));
    await tester.pumpAndSettle();
    await tester.tap(readChatSwitch());
    await tester.pump();
    expect(tester.widget<SwitchListTile>(readChatSwitch()).value, isTrue);
    expect(tester.widget<Slider>(find.byType(Slider).first).value, .8);

    await tester.pumpWidget(panel(second));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(readChatSwitch()).value, isFalse);
    expect(tester.widget<Slider>(find.byType(Slider).first).value, .2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await first.scheduler.close();
    await second.scheduler.close();
  });

  testWidgets('an unapplied save reflects actual disabled speech settings', (
    tester,
  ) async {
    final controller = AppController();
    addTearDown(controller.scheduler.close);
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    await tester.tap(readChatSwitch());
    await tester.pump();
    expect(tester.widget<SwitchListTile>(readChatSwitch()).value, isTrue);

    // A lock can happen while the settings route is still mounted. The
    // controller declines the update, so the panel must show its actual state.
    final apply = find.widgetWithText(FilledButton, 'Apply voice settings');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(controller.speechSettings.enabled, isFalse);
    expect(tester.widget<SwitchListTile>(readChatSwitch()).value, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.scheduler.close();
  });
}
