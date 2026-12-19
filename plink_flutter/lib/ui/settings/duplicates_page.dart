import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/library_store.dart';
import '../../models/pin.dart';
import '../../theme.dart';
import '../pins/pin_detail_page.dart';
import '../review/review_page.dart' show savedAgo;
import '../widgets/common.dart';

/// Lists links saved more than once, and combines them.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  bool _busy = false;

  Future<void> _combine(List<List<Pin>> groups) async {
    final extra = groups.fold(0, (n, g) => n + g.length - 1);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove $extra extra ${extra == 1 ? 'copy' : 'copies'}?'),
        content: const Text(
          'Each link is kept once, with every board and note from its '
          'copies. The extra copies are deleted on all your devices. This '
          'can’t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Combine'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final store = context.read<LibraryStore>();
    for (final group in groups) {
      // Looked up again, in case a sync changed them meanwhile.
      final current = group.map((p) => store.pinById(p.id)).nonNulls.toList();
      if (current.length > 1) await store.mergeDuplicates(current);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final groups = store.duplicates;
    final p = PlinkPalette.of(context);
    return Scaffold(
      backgroundColor: p.groupedBackground,
      appBar: AppBar(
        backgroundColor: p.groupedBackground,
        title: const Text('Duplicates'),
        actions: [
          if (groups.length > 1)
            TextButton(
              onPressed: _busy ? null : () => _combine(groups),
              child: const Text('Combine All'),
            ),
        ],
      ),
      body: groups.isEmpty
          ? const EmptyState(
              icon: Icons.done_all,
              title: 'No Duplicates',
              subtitle: 'Every link in your library is saved once.',
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  children: [
                    for (final group in groups)
                      GroupedSection(
                        children: [
                          for (final pin in group) _row(store, pin),
                          GroupedRow(
                            icon: Icons.merge,
                            title: 'Combine ${group.length} Pins',
                            isButton: true,
                            onTap: _busy ? null : () => _combine([group]),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _row(LibraryStore store, Pin pin) {
    final boards = pin.boardIds
        .map(store.boardById)
        .nonNulls
        .map((b) => b.name)
        .join(', ');
    return GroupedRow(
      title: pin.title.isEmpty ? pin.urlString : pin.title,
      subtitle: [
        'Saved ${savedAgo(pin.dateAdded)}',
        if (boards.isNotEmpty) boards,
        if (pin.isArchived) 'Archived',
      ].join(' · '),
      chevron: true,
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => PinDetailPage(pinId: pin.id))),
    );
  }
}
