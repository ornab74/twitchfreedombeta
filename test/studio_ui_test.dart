import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/core/secure_log.dart';
import 'package:twitch_freedom_ultra/security/vault.dart';
import 'package:twitch_freedom_ultra/studio/studio_controller.dart';
import 'package:twitch_freedom_ultra/ui/studio_screen.dart';

void main() {
  // A locked repository exercises the contained startup-error path before any
  // battery, camera, credential store, or filesystem plugin is invoked. The
  // studio's default scene state is enough to verify real layout/navigation.
  StudioController controller() =>
      StudioController(vault: VaultRepository(log: SecureLog()));

  testWidgets(
    'studio handles desktop, phone, landscape, and transient viewport sizes',
    (tester) async {
      final studio = controller();
      addTearDown(studio.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 930);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: StudioScreen(controller: studio, onViewMode: () {}),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final size in const <Size>[
        Size(390, 844),
        Size(844, 390),
        Size(438, 300),
        Size(438, 69),
        Size(300, 650),
        Size(1920, 1080),
      ]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'Viewport $size');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'compact studio exposes output settings and returns to viewing mode',
    (tester) async {
      final studio = controller();
      var viewRequests = 0;
      var remoteRequests = 0;
      addTearDown(studio.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: StudioScreen(
            controller: studio,
            onViewMode: () => viewRequests++,
            onRemoteControl: () => remoteRequests++,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Outputs'));
      await tester.pumpAndSettle();
      expect(find.text('Output destinations'), findsOneWidget);
      expect(find.text('Solo / dual'), findsOneWidget);
      await tester.ensureVisible(find.text('Settings'));
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Buffering and resource use'), findsOneWidget);
      expect(find.text('Connection security'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Secure phone control'));
      await tester.tap(find.byTooltip('Secure phone control'));
      expect(remoteRequests, 1);
      await tester.ensureVisible(find.text('Viewing mode'));
      await tester.tap(find.text('Viewing mode'));
      expect(viewRequests, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
