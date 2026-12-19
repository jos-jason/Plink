/// Runs an async write one at a time. A request made while one is running
/// is folded into a single extra run afterwards, so a burst of changes can
/// never interleave two writes in the same temp file, and the last run
/// always sees the latest state.
class SerialWriter {
  SerialWriter(this._write);

  final Future<void> Function() _write;
  Future<void>? _running;
  bool _again = false;

  /// Completes once everything requested so far has been written.
  Future<void> run() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _loop();
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        await _write();
      } while (_again);
    } finally {
      // Cleared in the same step as the last check, so no request falls
      // between the two.
      _running = null;
    }
  }
}
