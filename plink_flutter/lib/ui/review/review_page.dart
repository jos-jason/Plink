import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../data/library_store.dart';
import '../../models/board.dart';
import '../../models/pin.dart';
import '../../theme.dart';
import '../pins/pin_detail_page.dart';
import '../widgets/common.dart';

/// Opens Review for the whole library, or for one [board].
Future<void> openReview(BuildContext context, {Board? board}) =>
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ReviewPage(board: board),
      ),
    );

const _keepColor = Color(0xFF34A853);
const _archiveColor = Color(0xFF8E8E93);

({String label, String stamp, IconData icon, Color color}) _look(
  ReviewChoice choice,
) => switch (choice) {
  ReviewChoice.archive => (
    label: 'Archive',
    stamp: 'ARCHIVE',
    icon: Icons.archive_outlined,
    color: _archiveColor,
  ),
  ReviewChoice.favorite => (
    label: 'Favorite',
    stamp: 'FAVORITE',
    icon: Icons.favorite,
    color: plinkAccent,
  ),
  ReviewChoice.keep => (
    label: 'Keep',
    stamp: 'KEEP',
    icon: Icons.check,
    color: _keepColor,
  ),
};

/// A deck of old saves, one at a time: swipe right to keep, left to
/// archive, up to keep and favorite. Buttons and arrow keys do the same.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, this.board});

  final Board? board;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage>
    with SingleTickerProviderStateMixin {
  static const _ages = {
    7: '1 week',
    30: '1 month',
    90: '3 months',
    180: '6 months',
    365: '1 year',
  };

  /// How far a card must be dragged, or how fast flung, to decide it.
  static const _dragThreshold = 110.0;
  static const _flingVelocity = 800.0;

  late final _fly = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(() => setState(() => _offset = _path.value));

  Animation<Offset> _path = const AlwaysStoppedAnimation(Offset.zero);
  Offset _offset = Offset.zero;

  /// True while a decided card flies off, so it can't be decided twice.
  bool _deciding = false;

  /// The deck, fixed when Review opens so cards don't shuffle under a thumb.
  late List<String> _ids;
  final List<ReviewUndo> _undo = [];

  @override
  void initState() {
    super.initState();
    _deal();
  }

  @override
  void dispose() {
    _fly.dispose();
    super.dispose();
  }

  void _deal() {
    final queue = context.read<LibraryStore>().reviewQueue(board: widget.board);
    _ids = [for (final pin in queue) pin.id];
  }

  /// Cards still to decide; pins deleted or archived elsewhere drop out.
  List<Pin> _remaining(LibraryStore store) => [
    for (final id in _ids)
      if (store.pinById(id) case final pin? when !pin.isArchived) pin,
  ];

  ReviewChoice? _choiceFor(Offset offset, [Offset velocity = Offset.zero]) {
    final up = -offset.dy;
    if (up > offset.dx.abs()) {
      final decided =
          up > _dragThreshold || (up > 30 && -velocity.dy > _flingVelocity);
      return decided ? ReviewChoice.favorite : null;
    }
    final decided =
        offset.dx.abs() > _dragThreshold ||
        (offset.dx.abs() > 30 &&
            velocity.dx.abs() > _flingVelocity &&
            velocity.dx.sign == offset.dx.sign);
    if (!decided) return null;
    return offset.dx > 0 ? ReviewChoice.keep : ReviewChoice.archive;
  }

  Future<void> _animateTo(Offset target) async {
    _path = Tween(
      begin: _offset,
      end: target,
    ).animate(CurvedAnimation(parent: _fly, curve: Curves.easeOut));
    await _fly.forward(from: 0).orCancel.catchError((_) {});
  }

  Future<void> _decide(ReviewChoice choice) async {
    final store = context.read<LibraryStore>();
    final pin = _remaining(store).firstOrNull;
    if (_deciding || pin == null) return;
    _deciding = true;
    if (!MediaQuery.disableAnimationsOf(context)) {
      final size = MediaQuery.sizeOf(context);
      await _animateTo(switch (choice) {
        ReviewChoice.keep => Offset(size.width * 1.2, _offset.dy),
        ReviewChoice.archive => Offset(-size.width * 1.2, _offset.dy),
        ReviewChoice.favorite => Offset(_offset.dx, -size.height),
      });
      if (!mounted) return;
    }
    // Looked up again: a sync may have replaced the pin meanwhile.
    final current = store.pinById(pin.id);
    setState(() {
      _ids.remove(pin.id);
      _offset = Offset.zero;
      _deciding = false;
    });
    if (current != null) _undo.add(store.review(current, choice));
  }

  void _undoLast() {
    if (_deciding || _undo.isEmpty) return;
    final undo = _undo.removeLast();
    final restored = context.read<LibraryStore>().undoReview(undo);
    setState(() {
      _offset = Offset.zero;
      if (restored) _ids.insert(0, undo.pinId);
    });
  }

  void _setAge(int days) {
    context.read<LibraryStore>().reviewAfterDays = days;
    setState(_deal);
  }

  void _openDetail(Pin pin) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => PinDetailPage(pinId: pin.id)));

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final p = PlinkPalette.of(context);
    final pins = _remaining(store);
    final board = widget.board;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _decide(ReviewChoice.keep),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _decide(ReviewChoice.archive),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _decide(ReviewChoice.favorite),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undoLast,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _undoLast,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            centerTitle: true,
            title: Text(board == null ? 'Review' : 'Review ${board.name}'),
            actions: [
              IconButton(
                tooltip: 'Undo',
                icon: const Icon(Icons.undo),
                color: p.label,
                disabledColor: p.tertiaryLabel,
                onPressed: _undo.isEmpty ? null : _undoLast,
              ),
              PopupMenuButton<int>(
                tooltip: 'Review saves older than',
                icon: const Icon(Icons.schedule),
                onSelected: _setAge,
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    enabled: false,
                    height: 32,
                    child: Text('Saved or reviewed over'),
                  ),
                  for (final MapEntry(key: days, value: label) in _ages.entries)
                    CheckedPopupMenuItem(
                      value: days,
                      checked: days == store.reviewAfterDays,
                      child: Text('$label ago'),
                    ),
                ],
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            child: pins.isEmpty ? _done(store) : _deck(store, pins),
          ),
        ),
      ),
    );
  }

  Widget _done(LibraryStore store) {
    final age = _ages[store.reviewAfterDays] ?? '${store.reviewAfterDays} days';
    return _undo.isEmpty
        ? EmptyState(
            icon: Icons.done_all,
            title: 'Nothing to Review',
            subtitle:
                'Pins you saved over $age ago show up here, so you can keep '
                'the good ones and archive the rest.',
          )
        : EmptyState(
            icon: Icons.done_all,
            title: 'All Caught Up',
            subtitle:
                'You reviewed ${_undo.length} '
                '${_undo.length == 1 ? 'pin' : 'pins'}.',
            actionTitle: 'Done',
            onAction: () => Navigator.of(context).pop(),
          );
  }

  Widget _deck(LibraryStore store, List<Pin> pins) {
    final p = PlinkPalette.of(context);
    final top = pins.first;
    final leaning = _choiceFor(_offset);
    for (final pin in pins.take(2)) {
      if (pin.metadataFetched) continue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) store.ensureMetadata(pin);
      });
    }
    return Column(
      children: [
        Text(
          '${pins.length} left',
          style: TextStyle(fontSize: 13, color: p.secondaryLabel),
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (pins.length > 1)
                      ExcludeSemantics(
                        child: IgnorePointer(
                          child: Transform.scale(
                            scale: 0.95,
                            child: _ReviewCard(
                              key: ValueKey(pins[1].id),
                              pin: pins[1],
                            ),
                          ),
                        ),
                      ),
                    GestureDetector(
                      key: ValueKey(top.id),
                      onTap: () => _openDetail(top),
                      onPanStart: (_) {
                        if (!_deciding) _fly.stop();
                      },
                      onPanUpdate: (d) {
                        if (!_deciding) setState(() => _offset += d.delta);
                      },
                      onPanEnd: (d) {
                        if (_deciding) return;
                        final choice = _choiceFor(
                          _offset,
                          d.velocity.pixelsPerSecond,
                        );
                        choice == null
                            ? _animateTo(Offset.zero)
                            : _decide(choice);
                      },
                      child: Transform.translate(
                        offset: _offset,
                        child: Transform.rotate(
                          angle: (_offset.dx / 1400).clamp(-0.25, 0.25),
                          child: _ReviewCard(pin: top, stamp: leaning),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final choice in const [
                ReviewChoice.archive,
                ReviewChoice.favorite,
                ReviewChoice.keep,
              ])
                _ChoiceButton(choice: choice, onPressed: () => _decide(choice)),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({required this.choice, required this.onPressed});

  final ReviewChoice choice;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final look = _look(choice);
    final p = PlinkPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            tooltip: look.label,
            iconSize: 26,
            style: IconButton.styleFrom(
              fixedSize: const Size(60, 60),
              backgroundColor: p.fill,
              foregroundColor: look.color,
            ),
            icon: Icon(look.icon),
            onPressed: onPressed,
          ),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: Text(
              look.label,
              style: TextStyle(fontSize: 12, color: p.secondaryLabel),
            ),
          ),
        ],
      ),
    );
  }
}

/// One save in the deck: its picture, what it is, where it's filed, and
/// how long ago it was saved.
class _ReviewCard extends StatelessWidget {
  const _ReviewCard({super.key, required this.pin, this.stamp});

  final Pin pin;
  final ReviewChoice? stamp;

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final theme = Theme.of(context);
    final p = PlinkPalette.of(context);
    final boards = pin.boardIds
        .map(store.boardById)
        .nonNulls
        .map((b) => b.name)
        .join(', ');

    return PlinkCard(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ColoredBox(
                  color: p.fill,
                  child: pin.imagePath != null
                      ? StoredImage(pin.imagePath!, fit: BoxFit.contain)
                      : Center(
                          child: pin.faviconPath != null
                              ? SizedBox.square(
                                  dimension: 64,
                                  child: StoredImage(
                                    pin.faviconPath!,
                                    fit: BoxFit.contain,
                                  ),
                                )
                              : Icon(
                                  Icons.link,
                                  size: 56,
                                  color: p.tertiaryLabel,
                                ),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pin.title.isEmpty ? pin.urlString : pin.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (pin.domain.isNotEmpty)
                      Text(
                        pin.domain,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    if (pin.notes.isNotEmpty || pin.pageDescription.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          pin.notes.isNotEmpty
                              ? pin.notes
                              : pin.pageDescription,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        'Saved ${savedAgo(pin.dateAdded)}',
                        if (boards.isNotEmpty) boards,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (stamp case final choice?)
            Align(
              alignment: switch (choice) {
                ReviewChoice.keep => Alignment.topLeft,
                ReviewChoice.archive => Alignment.topRight,
                ReviewChoice.favorite => Alignment.center,
              },
              child: _Stamp(choice),
            ),
        ],
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp(this.choice);

  final ReviewChoice choice;

  @override
  Widget build(BuildContext context) {
    final look = _look(choice);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Transform.rotate(
        angle: switch (choice) {
          ReviewChoice.keep => -math.pi / 20,
          ReviewChoice.archive => math.pi / 20,
          ReviewChoice.favorite => 0.0,
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: look.color,
            borderRadius: BorderRadius.circular(AppConstants.cardCornerRadius),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(look.icon, size: 20, color: Colors.white),
                const SizedBox(width: 6),
                Text(
                  look.stamp,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "today", "3 weeks ago", "10 months ago".
@visibleForTesting
String savedAgo(DateTime date, {DateTime? now}) {
  final days = (now ?? DateTime.now()).difference(date).inDays;
  String ago(int n, String unit) => '$n $unit${n == 1 ? '' : 's'} ago';
  if (days < 1) return 'today';
  if (days < 14) return ago(days, 'day');
  if (days < 60) return ago(days ~/ 7, 'week');
  if (days < 365) return ago(days ~/ 30, 'month');
  return ago(days ~/ 365, 'year');
}
