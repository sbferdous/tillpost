import 'dart:io';

/// The folder that holds this computer's `.tillpost` files (offline sales queue, catalog copy, settings).
/// TILLPOST_HOME overrides HOME (the phone preview uses its own). Under `flutter test` every test file gets a fresh
/// temp folder: tests must never touch the real files (the offline sales queue!) nor each other (files run in parallel).
final String tillpostHome =
    Platform.environment['TILLPOST_HOME'] ??
    (Platform.environment.containsKey('FLUTTER_TEST')
        ? Directory.systemTemp.createTempSync('tillpost_test_').path
        : Platform.environment['HOME'] ?? '.');
