import 'package:app/widgets/error_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('error bubble shows above an open dialog, copies, closes', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: TextButton(onPressed: () => showDialog(context: context, builder: (_) => const AlertDialog(content: Text('window'))), child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    showErrorBubble(tester.element(find.text('window')), 'PosApiException: No product found for X.');
    await tester.pump();
    expect(find.text('No product found for X.'), findsOneWidget);
    // Hit-testable means it is drawn above the dialog's barrier.
    await tester.tap(find.byKey(const ValueKey('error_bubble_copy')));
    await tester.pump();
    expect(copied, 'No product found for X.');

    await tester.tap(find.byKey(const ValueKey('error_bubble_close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('error_bubble')), findsNothing);
    await tester.pump(const Duration(seconds: 21)); // no leftover timer
  });
}
