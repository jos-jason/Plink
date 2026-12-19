import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/library_store.dart';
import '../../models/pin.dart';
import '../widgets/board_glyph.dart';
import 'board_editor_dialog.dart';

Future<void> showBoardPicker(BuildContext context, Pin pin) => showDialog<void>(
  context: context,
  builder: (_) => ChangeNotifierProvider.value(
    value: context.read<LibraryStore>(),
    child: _BoardPicker(pin: pin),
  ),
);

class _BoardPicker extends StatefulWidget {
  const _BoardPicker({required this.pin});

  final Pin pin;

  @override
  State<_BoardPicker> createState() => _BoardPickerState();
}

class _BoardPickerState extends State<_BoardPicker> {
  /// Fixed when the picker opens, so ticking a board doesn't reshuffle it.
  late final List<String> _suggested = [
    for (final b in context.read<LibraryStore>().suggestBoards(
      widget.pin.urlString,
      widget.pin.title,
      max: 6,
    ))
      if (!widget.pin.boardIds.contains(b.id)) b.id,
  ].take(3).toList();

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    // Looked up by ID: a sync may have replaced it while this is open.
    final pin = store.pinById(widget.pin.id) ?? widget.pin;
    final suggested = _suggested.map(store.boardById).nonNulls.toList();
    final boards = [
      ...suggested,
      for (final b in store.boards)
        if (!_suggested.contains(b.id)) b,
    ];
    return AlertDialog(
      title: const Text('Add to Board'),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final board in boards)
              CheckboxListTile(
                secondary: BoardGlyph(board.boardIcon),
                title: Text(board.name),
                subtitle: suggested.contains(board)
                    ? const Text('Suggested')
                    : null,
                value: pin.boardIds.contains(board.id),
                onChanged: (checked) {
                  final ids = pin.boardIds.toSet();
                  checked == true ? ids.add(board.id) : ids.remove(board.id);
                  store.setBoards(pin, ids);
                },
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New Board'),
              onTap: () async {
                final board = await showBoardEditor(context);
                if (board != null) {
                  store.setBoards(pin, {...pin.boardIds, board.id});
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
