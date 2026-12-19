import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/library_store.dart';
import '../../models/board.dart';
import '../../theme.dart';
import '../widgets/board_glyph.dart';

/// Picks boards for a link being saved: the likeliest ones up front, the
/// rest a tap away.
class BoardChips extends StatefulWidget {
  const BoardChips({
    super.key,
    required this.suggested,
    required this.selected,
    required this.onChanged,
  });

  final List<Board> suggested;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  State<BoardChips> createState() => _BoardChipsState();
}

class _BoardChipsState extends State<BoardChips> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final boards = context.watch<LibraryStore>().boards;
    final p = PlinkPalette.of(context);
    final text = Theme.of(context).textTheme;
    // With nothing to suggest, every board is as good a guess as another.
    final showAll = _showAll || widget.suggested.isEmpty;
    final front = [
      ...widget.suggested,
      for (final b in boards)
        if (widget.selected.contains(b.id) &&
            !widget.suggested.any((s) => s.id == b.id))
          b,
    ];

    Widget chips(Iterable<Board> list) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final board in list)
          FilterChip(
            selected: widget.selected.contains(board.id),
            showCheckmark: false,
            selectedColor: plinkAccent,
            avatar: BoardGlyph(
              board.boardIcon,
              size: 18,
              color: widget.selected.contains(board.id)
                  ? Colors.white
                  : p.label,
            ),
            label: Text(board.name),
            labelStyle: text.bodyMedium?.copyWith(
              color: widget.selected.contains(board.id)
                  ? Colors.white
                  : p.label,
            ),
            onSelected: (on) => widget.onChanged(
              on
                  ? {...widget.selected, board.id}
                  : ({...widget.selected}..remove(board.id)),
            ),
          ),
      ],
    );

    if (boards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.suggested.isEmpty ? 'Boards' : 'Suggested Boards',
          style: text.labelLarge,
        ),
        const SizedBox(height: 8),
        chips(
          showAll
              ? [
                  ...front,
                  for (final b in boards)
                    if (!front.any((f) => f.id == b.id)) b,
                ]
              : front,
        ),
        if (!showAll)
          TextButton(
            onPressed: () => setState(() => _showAll = true),
            child: const Text('Show All Boards'),
          ),
      ],
    );
  }
}
