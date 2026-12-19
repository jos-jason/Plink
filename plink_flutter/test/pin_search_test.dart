import 'package:flutter_test/flutter_test.dart';
import 'package:plink/models/pin.dart';
import 'package:plink/services/pin_search.dart';

void main() {
  Pin pin(
    String title, {
    String url = 'https://example.com/p',
    String description = '',
    String notes = '',
    List<String>? boards,
  }) => Pin(
    urlString: url,
    title: title,
    domain: Uri.parse(url).host,
    pageDescription: description,
    notes: notes,
    boardIds: boards,
  );
  List<String> find(List<Pin> pins, String query) => [
    for (final p in searchPins(
      pins,
      query,
      boardName: (id) => {'b1': 'Pottery Tools'}[id],
    ))
      p.title,
  ];

  test('looks at descriptions, notes and board names; titles come first', () {
    final pins = [
      pin('In description', description: 'A walnut lamp'),
      pin('Walnut table'),
      pin('In notes', notes: 'matches the walnut shelf'),
      pin('Other', boards: ['b1']),
    ];
    expect(find(pins, 'walnut'), [
      'Walnut table',
      'In notes',
      'In description',
    ]);
    expect(find(pins, 'pottery'), ['Other']);
  });

  test('every word must match, in any order and any field', () {
    final pins = [
      pin('Blue ceramic mug', notes: 'gift for Sam'),
      pin('Blue shirt'),
    ];
    expect(find(pins, 'mug blue'), ['Blue ceramic mug']);
    expect(find(pins, 'sam mugs'), ['Blue ceramic mug']);
    expect(find(pins, 'blue lamp'), isEmpty);
  });

  test('ignores accents and case', () {
    expect(find([pin('Café Crème')], 'cafe CREME'), ['Café Crème']);
    expect(find([pin('Cafe')], 'café'), ['Cafe']);
  });

  test('ignores the query string of an address', () {
    expect(
      find([pin('Lamp', url: 'https://a.com/x?keywords=banana')], 'banana'),
      isEmpty,
    );
  });

  test('symbols in a search are plain text', () {
    expect(find([pin('C++ (2nd) book')], 'c++ (2nd)'), ['C++ (2nd) book']);
  });
}
