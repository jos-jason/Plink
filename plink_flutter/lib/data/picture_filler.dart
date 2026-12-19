import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../services/system_preview.dart';
import 'library_store.dart';

/// Finds pictures for pins that don't have one, a few seconds apart, while
/// Plink is open. Runs where the system can make link previews (iOS and
/// macOS); other devices get the pictures through sync.
class PictureFiller extends ChangeNotifier {
  PictureFiller(
    this.store, {
    this.startDelay = const Duration(seconds: 20),
    this.gap = const Duration(seconds: 4),
    this.rest = const Duration(minutes: 10),
    Random? random,
  }) : _random = random ?? Random();

  final LibraryStore store;

  /// Lets sync go first, which may bring pictures from another device.
  final Duration startDelay;

  /// Between pins, to stay light on the sites and the battery.
  final Duration gap;

  /// After several failures in a row, which means a problem with the
  /// network rather than with the pages.
  final Duration rest;

  final Random _random;
  Timer? _timer;
  int _failures = 0;
  String? _lastDomain;

  bool get isSupported => store.metadata.preview.isAvailable;

  /// Waiting for a connection that isn't metered.
  bool get waitingForWifi => _waitingForWifi;
  bool _waitingForWifi = false;

  void start() {
    if (isSupported) _next(startDelay);
  }

  void _next(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, step);
  }

  /// Fills one picture and plans the next.
  @visibleForTesting
  Future<void> step() async {
    final missing = store.fillPictures ? store.missingPictures : const [];
    if (missing.isEmpty) {
      // New pins, or ones sync brings, may need a picture later.
      _setWaiting(false);
      return _next(const Duration(minutes: 1));
    }
    // At random, so two devices rarely work on the same pin, and not the
    // same site twice in a row when there's a choice.
    final others = missing.where((p) => p.domain != _lastDomain).toList();
    final from = others.isEmpty ? missing : others;
    final pin = from[_random.nextInt(from.length)];
    _lastDomain = pin.domain;
    try {
      final result = await store.fillPicture(pin);
      _failures = result == FetchResult.unavailable ? _failures + 1 : 0;
      _setWaiting(false);
    } on MeteredNetworkException {
      _setWaiting(true);
      return _next(const Duration(minutes: 2));
    }
    if (_failures >= 5) {
      _failures = 0;
      return _next(rest);
    }
    _next(gap);
  }

  void _setWaiting(bool waiting) {
    if (waiting == _waitingForWifi || _disposed) return;
    _waitingForWifi = waiting;
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
