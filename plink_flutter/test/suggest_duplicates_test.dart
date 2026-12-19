import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:plink/data/library_store.dart';
import 'package:plink/data/picture_filler.dart';
import 'package:plink/models/pin.dart';
import 'package:plink/services/metadata_service.dart';
import 'package:plink/services/system_preview.dart';

final jpeg = img.encodeJpg(img.Image(width: 40, height: 20));

class FakePreview extends SystemPreview {
  FakePreview(this.answer);
  ({String title, Uint8List? image, Uint8List? icon})? Function(Uri url) answer;
  final asked = <Uri>[];

  @override
  bool get isAvailable => true;

  @override
  Future<({String title, Uint8List? image, Uint8List? icon})?> fetch(
    Uri url, {
    bool background = false,
  }) async {
    asked.add(url);
    return answer(url);
  }
}

void main() {
  late Directory dir;
  final stores = <LibraryStore>[];
  setUp(() => dir = Directory.systemTemp.createTempSync('plink_five'));
  tearDown(() {
    for (final s in stores) {
      s.dispose();
    }
    stores.clear();
    dir.deleteSync(recursive: true);
  });

  Future<LibraryStore> open([MetadataService? metadata]) async {
    final store = await LibraryStore.open(dir.path, metadata: metadata);
    stores.add(store);
    return store;
  }

  MetadataService service(int status, String body, SystemPreview preview) =>
      MetadataService(
        client: MockClient(
          (_) async => http.Response(
            body,
            status,
            headers: {'content-type': 'text/html'},
          ),
        ),
        preview: preview,
      );

  group('duplicates', () {
    test(
      'saving again files the pin and takes it out of the archive',
      () async {
        final store = await open();
        final a = store.createBoard('A'), b = store.createBoard('B');
        final pin = Pin(
          urlString: 'https://www.amazon.com/dp/B08N5WRWNW',
          boardIds: [a.id],
          metadataFetched: true,
        );
        store.addPin(pin);
        store.setArchived(pin, true);
        final found = store.findSaved(
          'https://amazon.com/gp/product/B08N5WRWNW?tag=x',
        )!;
        store.saveAgain(found, [a.id, b.id]);
        expect(store.pins, hasLength(1));
        expect(pin.boardIds, [a.id, b.id]);
        expect(pin.isArchived, isFalse);
      },
    );

    test(
      'combining keeps boards, notes, favorite, picture and first date',
      () async {
        final store = await open();
        final first = DateTime(2024);
        final old = Pin(
          urlString: 'https://a.com/x',
          title: 'Old',
          notes: 'one',
          boardIds: ['1'],
          dateAdded: first,
          isFavorite: true,
          metadataFetched: true,
        );
        final newer = Pin(
          urlString: 'https://www.a.com/x/',
          title: 'New',
          notes: 'two',
          boardIds: ['2'],
          dateAdded: DateTime(2025),
          metadataFetched: true,
        );
        store
          ..addPin(old)
          ..addPin(newer);
        await store.setImage(newer, jpeg, custom: true);
        store.addPin(Pin(urlString: 'https://a.com/y', metadataFetched: true));

        final kept = await store.mergeDuplicates(store.duplicates.single);
        expect(kept.id, newer.id);
        expect(kept.notes, 'two\n\none');
        expect(kept.boardIds.toSet(), {'1', '2'});
        expect(kept.isFavorite, isTrue);
        expect(kept.dateAdded, first);
        expect(store.pins, hasLength(2));
        expect(store.duplicates, isEmpty);
      },
    );
  });

  group('suggested boards', () {
    test('learns from titles and sites, and from new boards\' names', () async {
      final store = await open();
      final pots = store.createBoard('Pottery'),
          tech = store.createBoard('Gadgets');
      for (var i = 0; i < 4; i++) {
        store.addPin(
          Pin(
            urlString: 'https://clay.com/$i',
            title: 'Stoneware glaze $i',
            domain: 'clay.com',
            boardIds: [pots.id],
            metadataFetched: true,
          ),
        );
        store.addPin(
          Pin(
            urlString: 'https://chips.com/$i',
            title: 'USB charger $i',
            domain: 'chips.com',
            boardIds: [tech.id],
            metadataFetched: true,
          ),
        );
      }
      List<String> names(String url, String title) => [
        for (final b in store.suggestBoards(url, title)) b.name,
      ];
      expect(names('https://new.com/a', 'Blue glaze'), ['Pottery']);
      expect(names('https://chips.com/z', ''), ['Gadgets']);
      expect(names('https://new.com/a', 'Unheard of'), isEmpty);
      store.createBoard('Gardening');
      expect(
        names('https://new.com/a', 'Gardening gloves'),
        contains('Gardening'),
      );
    });
  });

  group('missing pictures', () {
    const robot = '<html><head><title>Amazon.com</title></head></html>';
    final url = Uri.parse('https://www.amazon.com/dp/B08N5WRWNW');

    test('a robot check is not a page; the system preview fills in', () async {
      final preview = FakePreview(
        (_) => (title: 'A Lamp', image: jpeg, icon: null),
      );
      final meta = await service(200, robot, preview).fetchMetadata(url);
      expect(meta.title, 'A Lamp');
      expect(meta.imageData, jpeg);
      expect(
        () => service(200, robot, FakePreview((_) => null)).fetchMetadata(url),
        throwsA(isA<PageRefusedException>()),
      );
    });

    test('a refused pin stays unfetched and keeps its place in the queue after a restart', () async {
      var store = await open(service(403, '', FakePreview((_) => null)));
      store.addPin(Pin(urlString: '$url', title: 'Mine', domain: 'amazon.com'));
      expect(
        await store.fillPicture(store.pins.single),
        FetchResult.unavailable,
      );
      expect(store.pins.single.metadataFetched, isFalse);
      expect(store.missingPictures, isEmpty);
      await store.save();
      store = await open(service(403, '', FakePreview((_) => null)));
      expect(store.missingPictures, hasLength(1));
    });

    test('filling barely changes the edit time and keeps the title', () async {
      final store = await open(
        service(
          200,
          robot,
          FakePreview((_) => (title: 'Shop title', image: jpeg, icon: null)),
        ),
      );
      final edited = DateTime(2025, 3, 4);
      store.addPin(Pin(urlString: '$url', title: 'Mine', dateModified: edited));
      expect(await store.fillPicture(store.pins.single), FetchResult.done);
      final pin = store.pins.single;
      expect(pin.title, 'Mine');
      expect(pin.imagePath, isNotNull);
      expect(
        pin.dateModified.difference(edited),
        const Duration(milliseconds: 1),
      );
    });

    test(
      'a page without a picture is remembered and not asked again',
      () async {
        final preview = FakePreview((_) => null);
        final store = await open(
          service(200, '<title>Plain page</title>', preview),
        );
        store.addPin(Pin(urlString: 'https://a.com/x'));
        expect(await store.fillPicture(store.pins.single), FetchResult.done);
        expect(store.missingPictures, isEmpty);
        await store.save();
        expect((await open()).missingPictures, isEmpty);
      },
    );

    test('the filler works through the library, and can be paused', () async {
      final preview = FakePreview((_) => (title: 'T', image: jpeg, icon: null));
      final store = await open(service(200, robot, preview));
      for (var i = 0; i < 3; i++) {
        store.addPin(Pin(urlString: 'https://a.com/$i'));
      }
      final filler = PictureFiller(store, gap: const Duration(hours: 1));
      store.fillPictures = false;
      await filler.step();
      expect(preview.asked, isEmpty);
      store.fillPictures = true;
      for (var i = 0; i < 4; i++) {
        await filler.step();
      }
      expect(preview.asked, hasLength(3));
      expect(store.missingPictures, isEmpty);
      filler.dispose();
    });
  });
}
