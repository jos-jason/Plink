import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plink/data/library_store.dart';
import 'package:plink/data/share_inbox.dart';

void main() {
  late Directory dir;
  late LibraryStore store;
  late ShareInbox inbox;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('plink_share');
    store = await LibraryStore.open('${dir.path}/app');
    inbox = ShareInbox(store, containerPath: () async => '${dir.path}/group');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void share(String name, Map<String, Object?> item) {
    final folder = Directory('${dir.path}/group/share/inbox')
      ..createSync(recursive: true);
    File('${folder.path}/$name.json').writeAsStringSync(jsonEncode(item));
  }

  test('writes boards for the extension, with SF Symbols', () async {
    store.createBoard('Recipes');
    store.createBoard('3D Printing');
    await inbox.start(listen: false);
    final json = jsonDecode(
      File('${dir.path}/group/share/boards.json').readAsStringSync(),
    );
    expect(
      [for (final b in json['boards']) '${b['name']}: ${b['symbol']}'],
      ['Recipes: fork.knife', '3D Printing: printer.fill'],
    );
  });

  test(
    'imports shared links as pins, oldest first, then empties the inbox',
    () async {
      final board = store.createBoard('Boats');
      share('b', {
        'url': 'https://example.com/second',
        'title': 'Second',
        'boardIds': [board.id, 'deleted-board'],
        'sharedAt': 2000,
      });
      share('a', {'url': 'https://example.com/first', 'sharedAt': 1000});
      share('c', {'url': 'not a link', 'sharedAt': 3000});

      await inbox.start(listen: false);

      expect(store.pins.map((p) => p.urlString), [
        'https://example.com/second',
        'https://example.com/first',
      ]);
      final second = store.pins.first;
      expect(second.title, 'Second');
      expect(second.domain, 'example.com');
      expect(second.boardIds, [board.id]);
      expect(second.metadataFetched, isFalse);
      expect(Directory('${dir.path}/group/share/inbox').listSync(), isEmpty);
    },
  );

  test('a link shared twice stays one pin, filed under both boards', () async {
    final a = store.createBoard('A'), b = store.createBoard('B');
    final told = <int>[];
    inbox = ShareInbox(
      store,
      containerPath: () async => '${dir.path}/group',
      onAlreadySaved: (pins) => told.add(pins.length),
    );
    share('1', {
      'url': 'https://example.com/x',
      'title': 'X',
      'boardIds': [a.id],
      'sharedAt': 1000,
    });
    share('2', {
      'url': 'https://www.example.com/x?utm_source=app',
      'boardIds': [b.id],
      'sharedAt': 2000,
    });
    await inbox.start(listen: false);
    expect(store.pins.single.boardIds, [a.id, b.id]);
    expect(told, [1]);
  });

  test('uses the picture the share sheet showed, and tidies it away', () async {
    share('1', {'url': 'https://example.com/x', 'title': 'X', 'sharedAt': 1});
    File('${dir.path}/group/share/inbox/1.jpg')
        .writeAsBytesSync(img.encodeJpg(img.Image(width: 40, height: 20)));
    await inbox.start(listen: false);
    expect(store.pins.single.imagePath, isNotNull);
    expect(Directory('${dir.path}/group/share/inbox').listSync(), isEmpty);
  });

  test('writes suggestions for the extension', () async {
    final board = store.createBoard('Boats');
    await inbox.start(listen: false);
    final json = jsonDecode(
      File('${dir.path}/group/share/suggest.json').readAsStringSync(),
    );
    expect(json['boat'], contains(board.id));
  });

  test('does nothing where there is no App Group', () async {
    final none = ShareInbox(store, containerPath: () async => null);
    await none.start(listen: false);
    expect(await none.importPending(), 0);
  });

  test('Android shares: finds the link in shared text', () {
    expect(
      AndroidShares.firstLink('Look at this! https://a.co/d/abc123.'),
      'https://a.co/d/abc123',
    );
    expect(
      AndroidShares.firstLink('https://www.instagram.com/p/XYZ/?igsh=1'),
      'https://www.instagram.com/p/XYZ/?igsh=1',
    );
    expect(AndroidShares.firstLink('no link here'), isNull);
  });

  test('a burst of board changes leaves one valid, current snapshot', () async {
    await inbox.start(listen: false);
    // Like a sync pull: many changes, writes started without waiting.
    final writes = <Future<void>>[];
    for (var i = 0; i < 40; i++) {
      store.createBoard('Board $i');
      writes.add(inbox.writeBoards());
    }
    await Future.wait(writes);
    await inbox.writeBoards();
    final json = jsonDecode(
      File('${dir.path}/group/share/boards.json').readAsStringSync(),
    );
    expect(json['boards'], hasLength(40));
    expect(json['boards'].last['name'], 'Board 39');
  });
}
