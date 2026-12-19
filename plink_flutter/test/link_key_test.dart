import 'package:flutter_test/flutter_test.dart';
import 'package:plink/services/link_key.dart';

void main() {
  void same(String a, String b) => expect(linkKey(a), linkKey(b));
  void differ(String a, String b) => expect(linkKey(a), isNot(linkKey(b)));

  test('the same product or video, however it was shared', () {
    same(
      'https://www.amazon.com/Some-Thing/dp/B08N5WRWNW/ref=sr_1_3?keywords=x&qid=1',
      'https://amazon.com/gp/aw/d/b08n5wrwnw?psc=1',
    );
    same(
      'https://youtu.be/abc123?si=zz',
      'https://m.youtube.com/watch?v=abc123&t=9',
    );
    same(
      'https://www.etsy.com/listing/99/a?ref=x',
      'https://etsy.com/listing/99',
    );
    same(
      'https://www.instagram.com/p/XY/?igsh=1',
      'https://instagram.com/reel/XY',
    );
    same(
      'http://www.example.com/a/?utm_source=x&b=2&a=1#top',
      'https://example.com/a?a=1&b=2',
    );
  });

  test('different pages stay different', () {
    differ(
      'https://www.amazon.com/dp/B08N5WRWNW',
      'https://www.amazon.com/dp/B08N5WRWNX',
    );
    differ(
      'https://www.amazon.com/dp/B08N5WRWNW',
      'https://www.amazon.ca/dp/B08N5WRWNW',
    );
    differ('https://shop.com/p?id=1', 'https://shop.com/p?id=2');
    differ('https://shop.com/Page', 'https://shop.com/page');
    differ('https://app.com/#/one', 'https://app.com/#/two');
    differ('https://youtu.be/abc', 'https://youtu.be/ABC');
  });

  test('odd addresses do not throw', () {
    for (final url in [
      '',
      'nonsense',
      'https://x.com/%zz',
      'https://x.com/?a=%ff',
    ]) {
      linkKey(url);
    }
  });
}
