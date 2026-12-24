import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twitch_freedom_ultra/state/app_controller.dart';
import 'package:twitch_freedom_ultra/ui/theme.dart';
import 'package:twitch_freedom_ultra/ui/widgets/chat_panel.dart';

void main() {
  testWidgets('replacing the chat workspace clears its unsent draft', (
    tester,
  ) async {
    final first = AppController();
    final next = AppController();
    addTearDown(first.scheduler.close);
    addTearDown(next.scheduler.close);
    Widget app(AppController controller) => MaterialApp(
      theme: FreedomTheme.fromProfile(controller.preferences.theme),
      home: Scaffold(
        body: ChatPanel(key: const ValueKey('chat'), controller: controller),
      ),
    );
    await tester.pumpWidget(app(first));
    await tester.enterText(
      find.byType(TextField),
      'Draft for the original workspace',
    );
    expect(find.text('Draft for the original workspace'), findsOneWidget);
    await tester.pumpWidget(app(next));
    await tester.pump();
    expect(find.text('Draft for the original workspace'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await first.scheduler.close();
    await next.scheduler.close();
  });
}
