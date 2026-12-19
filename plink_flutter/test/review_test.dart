import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plink/data/library_store.dart';
import 'package:plink/models/pin.dart';
import 'package:plink/services/backup_service.dart';
import 'package:plink/theme.dart';
import 'package:plink/ui/review/review_page.dart';
import 'package:provider/provider.dart';

void main() {
  late Directory dir;
  late LibraryStore store;
  final now = DateTime.now();

  Pin add(String title, {int days = 100, List<String>? boards}) {
    final pin = Pin(
      urlString: 'https://example.com/$title',
      title: title,
      domain: 'example.com',
      metadataFetched: true,
      dateAdded: now.subtract(Duration(days: days)),
      boardIds: boards,
    );
    store.addPin(pin);
    return pin;
  }

  List<String> titles(Iterable<Pin> pins) => [for (final p in pins) p.title];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('plink_review');
    store = await LibraryStore.open(dir.path);
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  group('library', () {
    test('queue holds old, undecided pins, oldest first', () {
      add('old', days: 200);
      add('older', days: 300);
      add('new', days: 3);
      add('loved', days: 400).isFavorite = true;
      add('gone', days: 400).archivedAt = now;
      add('seen', days: 400).reviewedAt = now;
      expect(titles(store.reviewQueue()), ['older', 'old']);
      store.reviewAfterDays = 250;
      expect(titles(store.reviewQueue()), ['older']);
    });

    test('a kept pin comes back once the age has passed again', () {
      store.review(add('a'), ReviewChoice.keep);
      expect(store.reviewQueue(), isEmpty);
      expect(
        store.reviewQueue(now: now.add(const Duration(days: 31))),
        hasLength(1),
      );
    });

    test('archived pins leave lists and boards but keep their board', () {
      final board = store.createBoard('Boats');
      final pin = add('a', boards: [board.id])..sortOrder = 0;
      add('b', boards: [board.id]).sortOrder = 1;
      store.setArchived(pin, true);
      expect(titles(store.activePins), ['b']);
      expect(titles(store.pinsIn(board)), ['b']);
      expect(titles(store.archivedPins), ['a']);
      expect(store.pins, hasLength(2), reason: 'sync and backup see them all');
      expect(store.nextSortOrder(board), 2);
      store.setArchived(pin, false);
      expect(titles(store.pinsIn(board)), ['a', 'b']);
    });

    test('undo restores every review choice', () {
      for (final choice in ReviewChoice.values) {
        final pin = add(choice.name);
        final undo = store.review(pin, choice);
        expect(store.reviewQueue().contains(pin), isFalse);
        expect(store.undoReview(undo), isTrue);
        expect(pin.isFavorite, isFalse);
        expect(pin.archivedAt, isNull);
        expect(pin.reviewedAt, isNull);
      }
    });

    test('state survives reopening and a backup round trip', () async {
      add('a').isFavorite = true;
      store
        ..setArchived(add('b'), true)
        ..reviewAfterDays = 90;
      await store.save();
      final reopened = await LibraryStore.open(dir.path);
      expect(reopened.reviewAfterDays, 90);
      expect(titles(reopened.favoritePins), ['a']);
      expect(titles(reopened.archivedPins), ['b']);

      final backup = BackupService.importJson(store.exportBackup());
      final byTitle = {for (final p in backup.pins) p.title: p};
      expect(byTitle['a']!.isFavorite, isTrue);
      expect(byTitle['b']!.isArchived, isTrue);
    });
  });

  group('deck', () {
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            theme: plinkTheme(Brightness.light),
            home: const ReviewPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Runs out the store's save timer, so none is left over.
    Future<void> settle(WidgetTester tester) =>
        tester.pump(const Duration(seconds: 1));

    testWidgets('swipes keep, archive and favorite; undo takes back', (
      tester,
    ) async {
      final pins = [
        add('one', days: 103),
        add('two', days: 102),
        add('three', days: 101),
      ];
      await open(tester);
      expect(find.text('3 left'), findsOneWidget);

      await tester.drag(find.text('one'), const Offset(250, 0));
      await tester.pumpAndSettle();
      expect(pins[0].reviewedAt, isNotNull);
      expect(pins[0].isArchived, isFalse);

      await tester.drag(find.text('two'), const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(pins[1].isArchived, isTrue);

      await tester.drag(find.text('three'), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(pins[2].isFavorite, isTrue);
      expect(find.text('All Caught Up'), findsOneWidget);

      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(pins[2].isFavorite, isFalse);
      expect(pins[1].isArchived, isFalse);
      expect(find.text('2 left'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('a small drag decides nothing', (tester) async {
      final pin = add('one');
      await open(tester);
      await tester.drag(find.text('one'), const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(pin.reviewedAt, isNull);
      expect(find.text('1 left'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('a double tap decides one card only', (tester) async {
      add('one', days: 102);
      final two = add('two', days: 101);
      await open(tester);
      await tester.tap(find.byTooltip('Archive'));
      await tester.tap(find.byTooltip('Archive'));
      await tester.pumpAndSettle();
      expect(store.archivedPins, hasLength(1));
      expect(two.isArchived, isFalse);
      await settle(tester);
    });

    testWidgets('arrow keys work, and a pin deleted elsewhere drops out', (
      tester,
    ) async {
      add('one', days: 103);
      final two = add('two', days: 102);
      final three = add('three', days: 101);
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(titles(store.archivedPins), ['one']);
      await store.removeRemotePin(two.id);
      await tester.pumpAndSettle();
      expect(find.text('1 left'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(three.isFavorite, isTrue);
      await settle(tester);
    });

    testWidgets('changing the age deals a new deck', (tester) async {
      add('fresh', days: 10);
      await open(tester);
      expect(find.text('Nothing to Review'), findsOneWidget);
      await tester.tap(find.byTooltip('Review saves older than'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 week ago'));
      await tester.pumpAndSettle();
      expect(find.text('1 left'), findsOneWidget);
      await settle(tester);
    });
  });

  test('savedAgo reads naturally', () {
    String ago(int days) =>
        savedAgo(now.subtract(Duration(days: days)), now: now);
    expect(
      [
        for (final d in [0, 1, 13, 14, 59, 60, 300, 364, 365, 800]) ago(d),
      ],
      [
        'today',
        '1 day ago',
        '13 days ago',
        '2 weeks ago',
        '8 weeks ago',
        '2 months ago',
        '10 months ago',
        '12 months ago',
        '1 year ago',
        '2 years ago',
      ],
    );
  });
}
