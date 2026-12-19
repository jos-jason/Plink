import '../models/pin.dart';

/// Pins matching every word of [query], best matches first. Looks at the
/// title, board names, notes, site, and the page's description; ignores
/// case, accents and plural endings ("cafes" finds "Café").
List<Pin> searchPins(
  Iterable<Pin> pins,
  String query, {
  required String? Function(String boardId) boardName,
}) {
  final words = foldText(query)
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map(_singular)
      .toList();
  if (words.isEmpty) return pins.toList();

  final hits = <({Pin pin, int score, int order})>[];
  for (final pin in pins) {
    final fields = [
      (foldText(pin.title), 8),
      (foldText(pin.boardIds.map(boardName).nonNulls.join(' ')), 4),
      (foldText(pin.notes), 4),
      (_address(pin), 2),
      (foldText(pin.pageDescription), 1),
    ];
    var score = 0;
    for (final word in words) {
      var best = 0;
      for (final (text, weight) in fields) {
        final at = text.indexOf(word);
        if (at < 0) continue;
        // A word that starts with it beats one that merely contains it.
        final starts = RegExp('(^|[^a-z0-9])${RegExp.escape(word)}');
        final value = starts.hasMatch(text) ? weight * 2 : weight;
        if (value > best) best = value;
      }
      if (best == 0) {
        score = 0;
        break;
      }
      score += best;
    }
    if (score > 0) hits.add((pin: pin, score: score, order: hits.length));
  }
  // Equal matches keep the order they came in (newest first, or the board's).
  hits.sort(
    (a, b) => a.score != b.score
        ? b.score.compareTo(a.score)
        : a.order.compareTo(b.order),
  );
  return [for (final h in hits) h.pin];
}

/// Site and path, without the query string: shop links carry whole search
/// phrases there, which matched nearly anything.
String _address(Pin pin) {
  final path = pin.url?.path ?? '';
  return foldText('${pin.domain} ${path.replaceAll(RegExp(r'[-_/+]'), ' ')}');
}

String _singular(String word) =>
    word.length > 3 && word.endsWith('s') && !word.endsWith('ss')
    ? word.substring(0, word.length - 1)
    : word;

/// Lower case, without accents.
String foldText(String text) {
  final lower = text.toLowerCase();
  if (!_accented.hasMatch(lower)) return lower;
  return lower.replaceAllMapped(_accented, (m) => _plain[m[0]] ?? m[0]!);
}

const _groups = {
  'a': 'àáâãäåāăą',
  'ae': 'æ',
  'c': 'çćč',
  'd': 'ďđ',
  'e': 'èéêëēėęě',
  'g': 'ğ',
  'i': 'ìíîïīįı',
  'l': 'ł',
  'n': 'ñńň',
  'o': 'òóôõöøō',
  'oe': 'œ',
  'r': 'ř',
  's': 'śšş',
  'ss': 'ß',
  't': 'ťţ',
  'u': 'ùúûüūůű',
  'y': 'ýÿ',
  'z': 'źżž',
  "'": '’‘',
};
final _plain = {
  for (final MapEntry(key: plain, value: letters) in _groups.entries)
    for (final letter in letters.split('')) letter: plain,
};
final _accented = RegExp('[${_groups.values.join()}]');
