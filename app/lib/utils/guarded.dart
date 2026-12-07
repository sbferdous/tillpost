/// Saving money must happen once: a second tap (or Enter) while the first save is still running does nothing.
final Set<String> _running = {};

Future<void> guarded(String key, Future<void> Function() save) async {
  if (!_running.add(key)) return;
  try {
    await save();
  } finally {
    _running.remove(key);
  }
}
