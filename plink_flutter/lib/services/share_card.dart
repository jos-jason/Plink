import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Amazon's link-preview pictures are share cards: the product, small, on a
/// white card in a decorative frame that changes with the season. Returns
/// just the product; any other picture comes back as it was.
Future<Uint8List> withoutShareCard(Uri url, Uint8List picture) async {
  final host = url.host.toLowerCase();
  final isAmazon =
      RegExp(r'(^|\.)amazon\.').hasMatch(host) ||
      const {'a.co', 'amzn.to', 'amzn.com'}.contains(host);
  if (!isAmazon) return picture;
  try {
    return await compute<Uint8List, Uint8List?>(cropShareCard, picture) ??
        picture;
  } catch (_) {
    return picture;
  }
}

/// The product on a share card, or null if this isn't one.
@visibleForTesting
Uint8List? cropShareCard(Uint8List bytes) {
  final card = img.decodeImage(bytes);
  if (card == null) return null;
  final w = card.width, h = card.height;
  if (w < 400 || (w / h - 1.91).abs() > 0.06) return null;

  bool white(int x, int y) {
    final p = card.getPixel(x, y);
    return p.r > 238 && p.g > 238 && p.b > 238;
  }

  // The card inside the frame. It runs off the bottom edge, and its top
  // corners are round, with the frame showing behind them.
  final left = (w * 0.045).round(), right = w - left;
  final top = (h * 0.08).round();
  bool corner(int x, int y) => y < h * 0.22 && (x < w * 0.11 || x > w * 0.89);

  // White down both sides is what makes it a card, not a wide photo.
  var checked = 0, blank = 0;
  for (var y = (h * 0.25).round(); y < h; y += 4) {
    for (final x in [left, left + 6, right - 7, right - 1]) {
      checked++;
      if (white(x, y)) blank++;
    }
  }
  if (blank < checked * 0.95) return null;

  var x0 = w, x1 = -1, y0 = h, y1 = -1;
  for (var y = top; y < h; y++) {
    for (var x = left; x < right; x++) {
      if (corner(x, y) || white(x, y)) continue;
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
    }
  }
  if (x1 - x0 < 40 || y1 - y0 < 40) return null;
  final pad = (h * 0.03).round();
  x0 = (x0 - pad).clamp(left, right);
  x1 = (x1 + pad).clamp(left, right);
  y0 = (y0 - pad).clamp(top, h);
  y1 = (y1 + pad).clamp(top, h);
  for (var y = y0; y < h * 0.22 && y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      if (corner(x, y)) card.setPixelRgb(x, y, 255, 255, 255);
    }
  }
  return img.encodeJpg(
    img.copyCrop(card, x: x0, y: y0, width: x1 - x0, height: y1 - y0),
    quality: 88,
  );
}
