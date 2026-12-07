import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/widgets/update_log.dart';

void main() {
  test('changelog lines parse newest-first and keep "|" inside notes', () {
    expect(parseChangelog('5|2026-11-09|Fix: allocation | Quality\n\njunk\n4|2026-11-08|Money view\n'), [
      (5, '2026-11-09', 'Fix: allocation | Quality'),
      (4, '2026-11-08', 'Money view'),
    ]);
  });

  testWidgets('shows the app version and the bundled update log', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: UpdateLog()))));
    await tester.pumpAndSettle();
    expect(find.text('This app: developer build'), findsOneWidget);
    expect(find.text('build 4'), findsOneWidget);
  });
}
