import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Thrown when background fetching should wait for Wi-Fi.
class MeteredNetworkException implements Exception {}

/// Apple's link previews (LinkPresentation), which the Swift app used too.
/// Shops that only show plain page requests a robot check still offer it a
/// title and picture. iOS and macOS only.
class SystemPreview {
  const SystemPreview();

  static const _channel = MethodChannel('plink/link_preview');

  bool get isAvailable => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  /// Null when there's no preview. [background] fetches refuse to use a
  /// metered connection ([MeteredNetworkException]).
  Future<({String title, Uint8List? image, Uint8List? icon})?> fetch(
    Uri url, {
    bool background = false,
  }) async {
    try {
      final found = await _channel.invokeMapMethod<String, Object?>('fetch', {
        'url': url.toString(),
        'background': background,
      });
      if (found == null) return null;
      return (
        title: found['title'] as String? ?? '',
        image: found['image'] as Uint8List?,
        icon: found['icon'] as Uint8List?,
      );
    } on PlatformException catch (e) {
      if (e.code == 'metered') throw MeteredNetworkException();
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
