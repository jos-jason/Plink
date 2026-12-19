import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../data/library_store.dart';
import '../../models/board.dart';
import '../../models/pin.dart';
import '../../services/metadata_service.dart';
import '../../theme.dart';
import '../boards/board_chips.dart';
import '../review/review_page.dart' show savedAgo;
import '../widgets/page_image_option.dart';
import 'pin_detail_page.dart';

class AddPinSheet extends StatefulWidget {
  const AddPinSheet({super.key, this.board});

  final Board? board;

  @override
  State<AddPinSheet> createState() => _AddPinSheetState();
}

class _AddPinSheetState extends State<AddPinSheet> {
  final _urlController = TextEditingController();
  Timer? _debounce;
  bool _fetching = false;
  PinMetadata? _metadata;
  int? _selectedImage;
  String _lastFetched = '';
  bool _saving = false;

  /// Whether the page couldn't be read, so the pin should try again later.
  bool _previewFailed = false;
  late Set<String> _boardIds = {?widget.board?.id};

  @override
  void initState() {
    super.initState();
    _pasteFromClipboard();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null &&
        text.normalizedUrlString.isValidUrl &&
        _urlController.text.isEmpty) {
      _urlController.text = text;
      _fetchPreview();
    }
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    final normalized = text.normalizedUrlString;
    if (!normalized.isValidUrl || normalized == _lastFetched) return;
    // Pasted full URLs fetch quickly; typing waits for a pause.
    final delay = Duration(milliseconds: text.contains('://') ? 200 : 800);
    _debounce = Timer(delay, _fetchPreview);
  }

  Future<void> _fetchPreview() async {
    final normalized = _urlController.text.normalizedUrlString;
    if (!normalized.isValidUrl || normalized == _lastFetched) return;
    final url = Uri.parse(normalized);
    _lastFetched = normalized;
    setState(() => _fetching = true);
    final store = context.read<LibraryStore>();
    PinMetadata metadata;
    var failed = false;
    try {
      metadata = await store.metadata.fetchMetadata(url);
    } catch (_) {
      // Preview failed; the user can still save without one.
      failed = true;
      metadata = PinMetadata(domain: url.displayDomain);
    }
    if (!mounted || _lastFetched != normalized) return;
    setState(() {
      _metadata = metadata;
      _previewFailed = failed;
      _selectedImage = null;
      _fetching = false;
    });
  }

  Future<void> _save() async {
    final normalized = _urlController.text.normalizedUrlString;
    if (!normalized.isValidUrl) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Invalid URL'),
          content: const Text('Please enter a valid web URL.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final store = context.read<LibraryStore>();
    final meta = _metadata;
    final pin = Pin(
      urlString: normalized,
      title: meta?.title ?? '',
      pageDescription: meta?.description ?? '',
      domain: meta?.domain ?? Uri.parse(normalized).displayDomain,
      boardIds: _boardIds.toList(),
      sortOrder: switch (store.boardById(_boardIds.firstOrNull ?? '')) {
        final board? => store.nextSortOrder(board),
        null => 0,
      },
    );

    if (meta != null) {
      if (meta.faviconData != null) {
        pin.faviconPath = await store.images.saveFavicon(
          meta.faviconData!,
          pin.id,
        );
      }
      pin.metadataFetched = !_previewFailed;
    }
    store.addPin(pin);

    final selected = _selectedImage;
    if (meta != null &&
        selected != null &&
        selected < meta.availableImageUrls.length) {
      final data = await store.metadata.downloadImage(
        meta.availableImageUrls[selected],
      );
      if (data != null) await store.setImage(pin, data, custom: true);
    } else if (meta?.imageData != null) {
      await store.setImage(pin, meta!.imageData!, custom: false);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = _metadata;
    final canSave =
        _urlController.text.trim().isNotEmpty && !_fetching && !_saving;
    final store = context.watch<LibraryStore>();
    final url = _urlController.text.normalizedUrlString;
    final saved = url.isValidUrl && !_saving ? store.findSaved(url) : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Link'),
        centerTitle: true,
        leadingWidth: 90,
        leading: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _saving
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : TextButton(
                    onPressed: canSave ? _save : null,
                    child: Text(
                      saved == null ? 'Save' : 'Save Again',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _urlController,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enabled: !_saving,
            decoration: InputDecoration(
              labelText: 'URL',
              hintText: 'https://example.com',
              border: const OutlineInputBorder(),
              helperText: meta == null && !_fetching
                  ? 'Paste or type a web link. A preview will load automatically.'
                  : null,
              suffixIcon: _fetching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
            onChanged: (v) {
              setState(() {});
              _onChanged(v);
            },
            onSubmitted: (_) => _fetchPreview(),
          ),
          if (saved != null) ...[
            const SizedBox(height: 16),
            _AlreadySaved(pin: saved, boardIds: _boardIds),
          ],
          if (meta != null && meta.title.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('Preview', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(meta.title, style: theme.textTheme.titleMedium),
            Text(
              meta.domain,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (meta != null && meta.availableImageUrls.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Choose an Image (${meta.availableImageUrls.length} found)',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 108,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: meta.availableImageUrls.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => PageImageOption(
                  url: meta.availableImageUrls[i],
                  selected: _selectedImage == i,
                  onTap: () => setState(
                    () => _selectedImage = _selectedImage == i ? null : i,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tap to select, tap again to deselect. If none is selected, the default image will be used.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (url.isValidUrl) ...[
            const SizedBox(height: 20),
            BoardChips(
              suggested: store.suggestBoards(url, meta?.title ?? ''),
              selected: _boardIds,
              onChanged: (ids) => setState(() => _boardIds = ids),
            ),
          ],
        ],
      ),
    );
  }
}

/// Says the link is already in the library, and offers what someone saving
/// it again probably wants.
class _AlreadySaved extends StatelessWidget {
  const _AlreadySaved({required this.pin, required this.boardIds});

  final Pin pin;

  /// Boards picked for the link being added.
  final Set<String> boardIds;

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final p = PlinkPalette.of(context);
    final text = Theme.of(context).textTheme;
    final boards = pin.boardIds
        .map(store.boardById)
        .nonNulls
        .map((b) => b.name)
        .join(', ');
    final adds = boardIds.any((id) => !pin.boardIds.contains(id));
    return Material(
      color: plinkAccent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Already in Plink', style: text.titleSmall),
            Text(
              [
                if (pin.title.isNotEmpty) pin.title,
                'Saved ${savedAgo(pin.dateAdded)}',
                if (boards.isNotEmpty) 'in $boards',
                if (pin.isArchived) 'archived',
              ].join(' · '),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(color: p.label),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => PinDetailPage(pinId: pin.id),
                    ),
                  ),
                  child: const Text('Open It'),
                ),
                if (adds || pin.isArchived)
                  TextButton(
                    onPressed: () {
                      store.saveAgain(pin, boardIds);
                      Navigator.of(context).pop();
                    },
                    child: Text(
                      adds ? 'Add It to These Boards' : 'Move to Library',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
