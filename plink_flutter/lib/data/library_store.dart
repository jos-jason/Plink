import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../constants.dart';
import '../models/board.dart';
import '../models/pin.dart';
import '../services/backup_service.dart';
import '../services/board_suggester.dart';
import '../services/image_storage.dart';
import '../services/link_key.dart';
import '../services/metadata_service.dart';
import '../services/serial_writer.dart';
import '../services/system_preview.dart';

/// A local edit to one pin or board, reported so sync can send it.
typedef LibraryChange = ({
  String kind,
  String id,
  bool deleted,
  DateTime modified,
});

/// What became of looking up a page.
enum FetchResult { done, gone, unavailable, busy }

enum ReviewChoice { keep, archive, favorite }

/// A pin's state from before a Review decision.
class ReviewUndo {
  const ReviewUndo._(
    this.pinId,
    this._isFavorite,
    this._archivedAt,
    this._reviewedAt,
  );

  final String pinId;
  final bool _isFavorite;
  final DateTime? _archivedAt;
  final DateTime? _reviewedAt;
}

/// The whole library, held in memory and persisted as one JSON file.
///
/// A single file keeps the port dependency-free on every platform; it's fine
/// for thousands of pins. Swap this for SQLite (drift) if libraries get huge.
class LibraryStore extends ChangeNotifier {
  LibraryStore._(this._file, this.images, this._metadata);

  final File _file;
  final ImageStorage images;
  final MetadataService _metadata;

  final List<Pin> _pins = [];
  final List<Board> _boards = [];
  final Set<String> _fetching = {};
  Timer? _saveTimer;

  static const pinKind = 'pin';
  static const boardKind = 'board';

  /// Told about every local change. Versions from other devices (the
  /// `putRemote`/`removeRemote` methods) aren't reported, so they aren't
  /// sent back.
  void Function(LibraryChange change)? onLocalChange;

  void _report(
    String kind,
    String id,
    DateTime modified, {
    bool deleted = false,
  }) => onLocalChange?.call((
    kind: kind,
    id: id,
    deleted: deleted,
    modified: modified,
  ));

  void _pinChanged(Pin pin) => _report(pinKind, pin.id, pin.dateModified);

  void _boardChanged(Board board) =>
      _report(boardKind, board.id, board.dateModified);

  static Future<LibraryStore> open(
    String supportDirectory, {
    MetadataService? metadata,
  }) async {
    final store = LibraryStore._(
      File(p.join(supportDirectory, AppConstants.libraryFileName)),
      ImageStorage(supportDirectory),
      metadata ?? MetadataService(),
    );
    await store._load();
    return store;
  }

  MetadataService get metadata => _metadata;

  /// Pins in the library (not archived), newest first.
  List<Pin> get activePins => pins.where((p) => !p.isArchived).toList();

  List<Pin> get favoritePins => activePins.where((p) => p.isFavorite).toList();

  /// Archived pins, most recently archived first.
  List<Pin> get archivedPins =>
      _pins.where((p) => p.isArchived).toList()
        ..sort((a, b) => b.archivedAt!.compareTo(a.archivedAt!));

  /// Every pin, archived ones included, newest first.
  List<Pin> get pins => List.unmodifiable(
    _pins.toList()..sort((a, b) => b.dateAdded.compareTo(a.dateAdded)),
  );

  List<Board> get boards => List.unmodifiable(
    _boards.toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
  );

  Board? boardById(String id) => _boards.where((b) => b.id == id).firstOrNull;

  Pin? pinById(String id) => _pins.where((p) => p.id == id).firstOrNull;

  /// A board's pins (not archived), in the user's order.
  List<Pin> pinsIn(Board board) =>
      _pins
          .where((p) => !p.isArchived && p.boardIds.contains(board.id))
          .toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  /// The sort order that puts a new pin last in [board]. Counts archived
  /// pins too, so one that comes back doesn't share a position.
  int nextSortOrder(Board board) => _pins
      .where((p) => p.boardIds.contains(board.id))
      .fold(0, (next, p) => p.sortOrder >= next ? p.sortOrder + 1 : next);

  /// Cover: the most recently added pin in the board that has an image.
  Pin? coverPinFor(Board board) {
    final withImages =
        _pins
            .where((p) => p.boardIds.contains(board.id) && p.imagePath != null)
            .toList()
          ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
    return withImages.firstOrNull;
  }

  bool isFetching(Pin pin) => _fetching.contains(pin.id);

  // MARK: Pins

  void addPin(Pin pin) {
    _pins.add(pin);
    _changed();
    _pinChanged(pin);
  }

  void updatePin(Pin pin) {
    pin.dateModified = DateTime.now();
    _changed();
    _pinChanged(pin);
  }

  Future<void> deletePin(Pin pin) async {
    _pins.removeWhere((p) => p.id == pin.id);
    _changed();
    _report(pinKind, pin.id, DateTime.now(), deleted: true);
    await images.delete(pin.imagePath);
    await images.delete(pin.faviconPath);
  }

  void setBoards(Pin pin, Set<String> boardIds) {
    pin.boardIds = boardIds.toList();
    updatePin(pin);
  }

  void setFavorite(Pin pin, bool favorite) {
    pin.isFavorite = favorite;
    updatePin(pin);
  }

  void setArchived(Pin pin, bool archived) {
    pin.archivedAt = archived ? DateTime.now() : null;
    updatePin(pin);
  }

  // MARK: Review

  /// How old a save must be to come up in Review. Kept on this device.
  int get reviewAfterDays => _reviewAfterDays;
  int _reviewAfterDays = 30;

  set reviewAfterDays(int days) {
    _reviewAfterDays = days;
    _changed();
  }

  /// Pins due for review, oldest first: in the library, not a favorite, and
  /// not saved or reviewed within [reviewAfterDays].
  List<Pin> reviewQueue({Board? board, DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(
      Duration(days: _reviewAfterDays),
    );
    DateTime since(Pin p) => p.reviewedAt ?? p.dateAdded;
    return (board == null ? activePins : pinsIn(board))
        .where((p) => !p.isFavorite && !since(p).isAfter(cutoff))
        .toList()
      ..sort((a, b) => since(a).compareTo(since(b)));
  }

  /// Applies a Review decision and returns what undoes it.
  ReviewUndo review(Pin pin, ReviewChoice choice) {
    final undo = ReviewUndo._(
      pin.id,
      pin.isFavorite,
      pin.archivedAt,
      pin.reviewedAt,
    );
    final now = DateTime.now();
    pin.reviewedAt = now;
    switch (choice) {
      case ReviewChoice.keep:
        break;
      case ReviewChoice.archive:
        pin.archivedAt = now;
      case ReviewChoice.favorite:
        pin.isFavorite = true;
    }
    updatePin(pin);
    return undo;
  }

  /// Puts a reviewed pin back as it was. False if it has since been deleted.
  bool undoReview(ReviewUndo undo) {
    final pin = pinById(undo.pinId);
    if (pin == null) return false;
    pin
      ..isFavorite = undo._isFavorite
      ..archivedAt = undo._archivedAt
      ..reviewedAt = undo._reviewedAt;
    updatePin(pin);
    return true;
  }

  /// Moves [pin] to [newIndex] within [board]'s ordering.
  void reorderInBoard(Board board, int oldIndex, int newIndex) {
    final ordered = pinsIn(board);
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    final now = DateTime.now();
    final movedPins = <Pin>[];
    for (var i = 0; i < ordered.length; i++) {
      if (ordered[i].sortOrder == i) continue;
      ordered[i]
        ..sortOrder = i
        ..dateModified = now;
      movedPins.add(ordered[i]);
    }
    _changed();
    movedPins.forEach(_pinChanged);
  }

  /// Saves a new main image for [pin] from raw bytes.
  Future<bool> setImage(Pin pin, Uint8List data, {required bool custom}) async {
    final saved = await images.saveImage(data, pin.id);
    if (saved == null) return false;
    final old = pin.imagePath;
    pin
      ..imagePath = saved.filename
      ..imageAspectRatio = saved.aspectRatio
      ..isCustomImage = custom
      ..metadataFetched = true;
    updatePin(pin);
    if (old != saved.filename) await images.delete(old);
    return true;
  }

  /// Pins that couldn't be fetched this time (offline, or refused by the
  /// site). They're left unfetched, and tried again after a restart.
  final Set<String> _tried = {};

  /// Fetches title, image and favicon for a pin that hasn't been fetched yet.
  /// Safe to call repeatedly; concurrent calls for one pin are coalesced.
  Future<void> ensureMetadata(Pin pin) async {
    if (pin.metadataFetched || _tried.contains(pin.id)) return;
    await _fetch(pin);
  }

  /// Fetches again, replacing what was fetched before (but never an image
  /// the user chose). Nothing is lost if it fails, which returns false.
  Future<bool> refreshMetadata(Pin pin) async =>
      await _fetch(pin, replace: true) == FetchResult.done;

  Future<FetchResult> _fetch(
    Pin pin, {
    bool replace = false,
    bool background = false,
  }) async {
    if (!_fetching.add(pin.id)) return FetchResult.busy;
    if (!background) notifyListeners();
    PinMetadata? meta;
    var gone = false;
    try {
      final url = pin.url;
      if (url == null) {
        gone = true;
      } else {
        meta = await _metadata.fetchMetadata(url, background: background);
      }
    } on MeteredNetworkException {
      _fetching.remove(pin.id);
      rethrow;
    } on PageGoneException {
      gone = true;
    } catch (e) {
      debugPrint('Metadata fetch failed for ${pin.domain}: $e');
    }
    _fetching.remove(pin.id);

    // Sync may have replaced or removed the pin meanwhile.
    final current = pinById(pin.id);
    if (current == null) return FetchResult.done;
    if (meta == null && !gone) {
      _tried.add(pin.id);
      notifyListeners();
      return FetchResult.unavailable;
    }
    if (meta != null) await _apply(current, meta, replace: replace);
    current.metadataFetched = true;
    if (current.imagePath == null) {
      _noPicture.add(current.id);
    } else {
      _noPicture.remove(current.id);
    }
    _filled(current);
    return gone ? FetchResult.gone : FetchResult.done;
  }

  Future<void> _apply(Pin pin, PinMetadata meta, {bool replace = false}) async {
    if (pin.title.isEmpty || MetadataService.isRefusalTitle(pin.title)) {
      pin.title = meta.title;
    }
    if (pin.pageDescription.isEmpty) pin.pageDescription = meta.description;
    if (pin.domain.isEmpty) pin.domain = meta.domain;
    if (meta.imageData != null &&
        !pin.isCustomImage &&
        (replace || pin.imagePath == null)) {
      final saved = await images.saveImage(meta.imageData!, pin.id);
      if (saved != null) {
        final old = pin.imagePath;
        pin
          ..imagePath = saved.filename
          ..imageAspectRatio = saved.aspectRatio;
        if (old != saved.filename) await images.delete(old);
      }
    }
    if (meta.faviconData != null && pin.faviconPath == null) {
      pin.faviconPath = await images.saveFavicon(meta.faviconData!, pin.id);
    }
  }

  /// Records details Plink filled in by itself. The pin counts as barely
  /// newer than it was, so an edit the user made on another device, even
  /// one from before this, still wins when the two meet.
  void _filled(Pin pin) {
    pin.dateModified = pin.dateModified.add(const Duration(milliseconds: 1));
    _changed();
    _pinChanged(pin);
  }

  // MARK: Missing pictures

  /// Pins whose page turned out to have no picture. Kept on this device.
  final Set<String> _noPicture = {};

  bool get fillPictures => _fillPictures;
  bool _fillPictures = true;

  set fillPictures(bool on) {
    _fillPictures = on;
    _changed();
  }

  /// Pins with no picture that are still worth trying, library first.
  List<Pin> get missingPictures => [
    for (final pin in [...activePins, ...archivedPins])
      if (pin.imagePath == null &&
          !pin.isCustomImage &&
          !_noPicture.contains(pin.id) &&
          !_tried.contains(pin.id))
        pin,
  ];

  /// Looks for a picture for [pin] without disturbing anything. Throws
  /// [MeteredNetworkException] when it should wait for Wi-Fi.
  Future<FetchResult> fillPicture(Pin pin) => _fetch(pin, background: true);

  // MARK: Duplicates

  /// A saved pin for the same page as [url], however it was shared; one in
  /// the library rather than the archive, if both exist.
  Pin? findSaved(String url) {
    final key = linkKey(url);
    final same = _pins.where((p) => linkKey(p.urlString) == key).toList();
    return same.where((p) => !p.isArchived).firstOrNull ?? same.firstOrNull;
  }

  /// Saving a link that's already here: files [pin] under [boardIds] too,
  /// and brings it back from the archive.
  void saveAgain(Pin pin, Iterable<String> boardIds) {
    final added = boardIds.where((id) => !pin.boardIds.contains(id)).toList();
    if (added.isEmpty && !pin.isArchived) return;
    pin
      ..boardIds = [...pin.boardIds, ...added]
      ..archivedAt = null;
    updatePin(pin);
  }

  /// Sets of pins that save the same page, oldest first within each.
  List<List<Pin>> get duplicates => _duplicates ??= _findDuplicates();
  List<List<Pin>>? _duplicates;

  List<List<Pin>> _findDuplicates() {
    final byKey = <String, List<Pin>>{};
    for (final pin in pins.reversed) {
      byKey.putIfAbsent(linkKey(pin.urlString), () => []).add(pin);
    }
    return [
      for (final group in byKey.values)
        if (group.length > 1) group,
    ];
  }

  /// Combines pins for the same page into one, keeping every board and
  /// note, and the best picture and title. Returns the pin that's left.
  Future<Pin> mergeDuplicates(List<Pin> group) async {
    int worth(Pin p) => p.isCustomImage && p.imagePath != null
        ? 2
        : p.imagePath != null
        ? 1
        : 0;
    final ranked = group.toList()
      ..sort((a, b) {
        final order = worth(b).compareTo(worth(a));
        return order != 0 ? order : a.dateAdded.compareTo(b.dateAdded);
      });
    final keep = ranked.first;
    final others = ranked.skip(1).toList();
    for (final other in others) {
      if (keep.title.isEmpty) keep.title = other.title;
      if (keep.pageDescription.isEmpty) {
        keep.pageDescription = other.pageDescription;
      }
      final note = other.notes.trim();
      if (note.isNotEmpty && !keep.notes.contains(note)) {
        keep.notes = keep.notes.trim().isEmpty
            ? note
            : '${keep.notes.trim()}\n\n$note';
      }
      if (other.dateAdded.isBefore(keep.dateAdded)) {
        keep.dateAdded = other.dateAdded;
      }
    }
    keep
      ..boardIds = {for (final p in ranked) ...p.boardIds}.toList()
      ..isFavorite = ranked.any((p) => p.isFavorite)
      ..archivedAt = ranked.every((p) => p.isArchived) ? keep.archivedAt : null;
    updatePin(keep);
    for (final other in others) {
      await deletePin(other);
    }
    return keep;
  }

  // MARK: Suggested boards

  BoardSuggester? _suggester;

  /// Learned from the library as it is now; relearned after changes.
  BoardSuggester get suggester =>
      _suggester ??= BoardSuggester.learn(_pins, _boards);

  List<Board> suggestBoards(String url, String title, {int max = 4}) =>
      suggester.suggest(url, title, max: max).map(boardById).nonNulls.toList();

  // MARK: Boards

  Board createBoard(String name, {String icon = 'folder'}) {
    final nextOrder = _boards.isEmpty
        ? 0
        : _boards.map((b) => b.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final board = Board(name: name, icon: icon, sortOrder: nextOrder);
    _boards.add(board);
    _changed();
    _boardChanged(board);
    return board;
  }

  void updateBoard(Board board) {
    board.dateModified = DateTime.now();
    _changed();
    _boardChanged(board);
  }

  /// Deletes the board; its pins stay in the library.
  void deleteBoard(Board board) {
    _boards.removeWhere((b) => b.id == board.id);
    final now = DateTime.now();
    final affected = [
      for (final pin in _pins)
        if (pin.boardIds.remove(board.id)) pin..dateModified = now,
    ];
    _changed();
    _report(boardKind, board.id, now, deleted: true);
    affected.forEach(_pinChanged);
  }

  void reorderBoards(int oldIndex, int newIndex) {
    final ordered = boards.toList();
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    final now = DateTime.now();
    final changed = <Board>[];
    for (var i = 0; i < ordered.length; i++) {
      if (ordered[i].sortOrder == i) continue;
      ordered[i]
        ..sortOrder = i
        ..dateModified = now;
      changed.add(ordered[i]);
    }
    _changed();
    changed.forEach(_boardChanged);
  }

  // MARK: Versions from other devices (not reported to onLocalChange)

  /// Adds or replaces a pin, deleting image files the old version used.
  Future<void> putRemotePin(Pin pin) async {
    final index = _pins.indexWhere((p) => p.id == pin.id);
    final old = index < 0 ? null : _pins[index];
    if (old == null) {
      _pins.add(pin);
    } else {
      _pins[index] = pin;
    }
    _changed();
    if (old != null) {
      if (old.imagePath != pin.imagePath) await images.delete(old.imagePath);
      if (old.faviconPath != pin.faviconPath) {
        await images.delete(old.faviconPath);
      }
    }
  }

  Future<void> removeRemotePin(String id) async {
    final pin = pinById(id);
    if (pin == null) return;
    _pins.remove(pin);
    _changed();
    await images.delete(pin.imagePath);
    await images.delete(pin.faviconPath);
  }

  void putRemoteBoard(Board board) {
    _boards
      ..removeWhere((b) => b.id == board.id)
      ..add(board);
    _changed();
  }

  /// Removes a board deleted elsewhere. Its pins' memberships are dropped
  /// here too; the other device sends those pins as well.
  void removeRemoteBoard(String id) {
    _boards.removeWhere((b) => b.id == id);
    for (final pin in _pins) {
      pin.boardIds.remove(id);
    }
    _changed();
  }

  // MARK: Backup

  String exportBackup() => BackupService.exportJson(pins: pins, boards: boards);

  /// Adds a backup's pins and boards, skipping any IDs already present.
  /// Returns the number of pins added.
  int importBackup(String json) {
    final data = BackupService.importJson(json);
    final boardIds = _boards.map((b) => b.id).toSet();
    final pinIds = _pins.map((p) => p.id).toSet();
    final knownBoards = {...boardIds, ...data.boards.map((b) => b.id)};
    final newPins = data.pins.where((p) => pinIds.add(p.id)).toList();
    for (final pin in newPins) {
      pin.boardIds.removeWhere((id) => !knownBoards.contains(id));
    }
    final newBoards = data.boards.where((b) => boardIds.add(b.id)).toList();
    _boards.addAll(newBoards);
    _pins.addAll(newPins);
    _changed();
    newBoards.forEach(_boardChanged);
    newPins.forEach(_pinChanged);
    return newPins.length;
  }

  // MARK: Persistence

  /// Bumped when an upgrade step is added to [_upgradeFrom].
  static const _fileVersion = 2;

  void _upgradeFrom(int version) {
    if (version < 2) {
      // Version 1 only looked for og:image, so pages without one (Amazon,
      // many shops) got just their logo. Fetch those pins again.
      for (final pin in _pins) {
        if (pin.imagePath == null && !pin.isCustomImage) {
          pin.metadataFetched = false;
        }
      }
    }
    _saveTimer = Timer(Duration.zero, save);
  }

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final json =
          jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      _boards.addAll((json['boards'] as List).map((b) => Board.fromJson(b)));
      _pins.addAll((json['pins'] as List).map((p) => Pin.fromJson(p)));
      _reviewAfterDays = json['reviewAfterDays'] as int? ?? _reviewAfterDays;
      _fillPictures = json['fillPictures'] as bool? ?? true;
      _noPicture.addAll((json['noPicture'] as List? ?? []).cast<String>());
      if ((json['version'] as int? ?? 1) < _fileVersion) {
        _upgradeFrom(json['version'] as int? ?? 1);
      }
    } catch (e) {
      // Keep the unreadable file rather than overwriting it on next save.
      final backup =
          '${_file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}';
      await _file.rename(backup);
      debugPrint('Library file unreadable, moved to $backup: $e');
    }
  }

  void _changed() {
    _suggester = null;
    _duplicates = null;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), save);
  }

  late final _writer = SerialWriter(_saveOnce);

  /// Writes the library atomically (temp file + rename), one save at a time.
  Future<void> save() {
    _saveTimer?.cancel();
    return _writer.run();
  }

  Future<void> _saveOnce() async {
    final json = jsonEncode({
      'version': _fileVersion,
      'reviewAfterDays': _reviewAfterDays,
      'fillPictures': _fillPictures,
      'noPicture': _noPicture.where((id) => pinById(id) != null).toList(),
      'boards': _boards.map((b) => b.toJson()).toList(),
      'pins': _pins.map((p) => p.toJson()).toList(),
    });
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(_file.path);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
