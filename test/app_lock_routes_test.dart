import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/core/result.dart';
import 'package:twitch_freedom_ultra/state/app_controller.dart';
import 'package:twitch_freedom_ultra/ui/app.dart';
import 'package:twitch_freedom_ultra/ui/home_screen.dart';
import 'package:twitch_freedom_ultra/ui/unlock_screen.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late AppController controller;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'twitch-modal-lock-test-',
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (call) async => directory.path,
    );
    FlutterSecureStorage.setMockInitialValues({});
    controller = AppController();
    // Keep native I/O and initial service futures outside the widget fake clock.
    final result = await controller.createVault(
      'widget-lock-test-passphrase',
      remember: false,
    );
    expect(result, isA<AppSuccess<void>>());
  });

  tearDownAll(() async {
    await controller.scheduler.close();
    controller.dispose();
    await controller.speech.close();
    await controller.vault.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets(
    'vault lock removes nested private dialogs without an animation',
    (tester) async {
      // Exercise the real vault/controller lifecycle in an isolated temporary
      // directory. No Twitch account, microphone, or publishing connection exists.
      expect(controller.unlocked, isTrue);
      await tester.pumpWidget(TwitchFreedomApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));

      unawaited(
        showModalBottomSheet<void>(
          context: tester.element(find.byType(HomeScreen)),
          builder: (_) => const SizedBox(
            height: 120,
            child: Text('Private stream settings'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('Private stream settings')),
          builder: (_) => const AlertDialog(
            content: SelectableText('Private pairing secret'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Private pairing secret'), findsOneWidget);

      final locking = tester.runAsync(controller.lock);
      await tester.pump();

      expect(controller.unlocked, isFalse);
      expect(navigator.mounted, isFalse);
      expect(find.byType(UnlockScreen), findsOneWidget);
      expect(
        find.text('Private pairing secret', skipOffstage: false),
        findsNothing,
      );
      expect(
        find.text('Private stream settings', skipOffstage: false),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await locking;
      await tester.runAsync(() async {
        await controller.scheduler.close();
        controller.dispose();
        await controller.speech.close();
        await controller.vault.close();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
