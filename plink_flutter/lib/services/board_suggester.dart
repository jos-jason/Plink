import 'dart:math' as math;

import '../models/board.dart';
import '../models/pin.dart';
import 'pin_search.dart';

/// Suggests boards for a link from how the library is already filed: each
/// word of a title, and each site, votes for the boards it usually ends up
/// in. Everything stays on the device.
class BoardSuggester {
  BoardSuggester._(this._votes);

  /// Word (or `@site`) → board ID → how strongly it points there.
  final Map<String, Map<String, double>> _votes;

  factory BoardSuggester.learn(Iterable<Pin> pins, Iterable<Board> boards) {
    final known = {for (final b in boards) b.id};
    final seen = <String, int>{};
    final filed = <String, Map<String, int>>{};
    for (final pin in pins) {
      final ids = pin.boardIds.where(known.contains).toSet();
      if (ids.isEmpty) continue;
      for (final word in wordsFor(pin.urlString, pin.title)) {
        seen[word] = (seen[word] ?? 0) + 1;
        final counts = filed.putIfAbsent(word, () => {});
        for (final id in ids) {
          counts[id] = (counts[id] ?? 0) + 1;
        }
      }
    }
    final votes = <String, Map<String, double>>{};
    filed.forEach((word, counts) {
      final n = seen[word]!;
      // Words seen more often are trusted more; words spread over many
      // boards say little about any one of them.
      final trust = n / (n + 1.5);
      votes[word] = {
        for (final MapEntry(key: id, value: c) in counts.entries)
          id: trust * math.pow(c / n, 1.5),
      };
    });
    // A board's own name and its icon's keywords, so new boards get
    // suggested before anything is in them.
    for (final board in boards) {
      for (final word in {
        ..._words(board.name),
        for (final k in board.boardIcon.keywords) ..._words(k),
      }) {
        final v = votes.putIfAbsent(word, () => {});
        v[board.id] = (v[board.id] ?? 0) + 0.25;
      }
    }
    return BoardSuggester._(votes);
  }

  /// The likeliest boards, best first; empty when nothing points anywhere.
  List<String> suggest(String url, String title, {int max = 4}) {
    final scores = <String, double>{};
    for (final word in wordsFor(url, title)) {
      _votes[word]?.forEach((id, v) => scores[id] = (scores[id] ?? 0) + v);
    }
    final ids = scores.keys.where((id) => scores[id]! >= 0.12).toList()
      ..sort((a, b) {
        final order = scores[b]!.compareTo(scores[a]!);
        return order != 0 ? order : a.compareTo(b);
      });
    return ids.take(max).toList();
  }

  /// The votes for the share extensions, which add them up the same way.
  /// Weak ones are left out to keep the file small.
  Map<String, Map<String, double>> export() => {
    for (final MapEntry(key: word, value: votes) in _votes.entries)
      if (votes.values.any((v) => v >= 0.1))
        word: {
          for (final MapEntry(key: id, value: v) in votes.entries)
            if (v >= 0.02) id: double.parse(v.toStringAsFixed(3)),
        },
  };

  /// The words that vote for a link: its title's, or its address's while
  /// the title isn't known, plus its site. The extensions'
  /// `BoardSuggester.words` must split text the same way.
  static Set<String> wordsFor(String url, String title) {
    final uri = Uri.tryParse(url);
    final host = (uri?.host ?? '').toLowerCase().replaceFirst('www.', '');
    return {
      ..._words(title.trim().isEmpty ? uri?.path ?? '' : title),
      if (host.isNotEmpty) '@$host',
    };
  }

  static Iterable<String> _words(String text) => foldText(text)
      .split(RegExp('[^a-z0-9]+'))
      .where((w) => w.length > 1 && !RegExp(r'^\d+$').hasMatch(w))
      .where((w) => !_common.contains(w))
      .map(
        (w) => w.length > 4 && w.endsWith('s') && !w.endsWith('ss')
            ? w.substring(0, w.length - 1)
            : w,
      );

  static const _common = {
    'the',
    'an',
    'and',
    'or',
    'of',
    'for',
    'to',
    'in',
    'on',
    'with',
    'by',
    'from',
    'your',
    'you',
    'is',
    'are',
    'as',
    'at',
    'it',
    'its',
    'this',
    'that',
    'amazon',
    'com',
    'etsy',
    'www',
    'new',
    'buy',
    'shop',
    'online',
    'best',
    'men',
    'women',
    'dp',
    'gp',
    'aw',
    'ref',
    'html',
    'product',
    'products',
    'listing',
    'us',
    'en',
  };
}
