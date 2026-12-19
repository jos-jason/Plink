import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plink/services/share_card.dart';

void main() {
  img.Image card() {
    // Drawn taller, so the card runs off the bottom edge like the real ones.
    final c = img.Image(width: 1024, height: 700);
    img.fill(c, color: img.ColorRgb8(20, 110, 60));
    img.fillRect(
      c,
      x1: 32,
      y1: 32,
      x2: 991,
      y2: 690,
      radius: 50,
      color: img.ColorRgb8(255, 255, 255),
    );
    img.fillRect(
      c,
      x1: 400,
      y1: 100,
      x2: 600,
      y2: 450,
      color: img.ColorRgb8(90, 20, 120),
    );
    return img.copyCrop(c, x: 0, y: 0, width: 1024, height: 536);
  }

  test('keeps only the product from an Amazon share card', () async {
    final bytes = img.encodePng(card());
    final out = img.decodeImage(
      await withoutShareCard(Uri.parse('https://www.amazon.com/dp/X'), bytes),
    )!;
    expect(out.width, closeTo(232, 6));
    expect(out.height, closeTo(382, 6));
  });

  test('leaves other pictures alone', () async {
    final bytes = img.encodePng(card());
    expect(
      await withoutShareCard(Uri.parse('https://etsy.com/x'), bytes),
      same(bytes),
    );
    final photo = img.Image(width: 1024, height: 536);
    img.fill(photo, color: img.ColorRgb8(90, 120, 200));
    expect(cropShareCard(img.encodePng(photo)), isNull);
  });
}
