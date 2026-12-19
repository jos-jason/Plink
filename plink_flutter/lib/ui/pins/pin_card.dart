import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../data/library_store.dart';
import '../../models/pin.dart';
import '../../theme.dart';
import '../widgets/common.dart';

class PinCard extends StatefulWidget {
  const PinCard({super.key, required this.pin, required this.onTap});

  final Pin pin;
  final VoidCallback onTap;

  @override
  State<PinCard> createState() => _PinCardState();
}

class _PinCardState extends State<PinCard> {
  @override
  void initState() {
    super.initState();
    _fetchIfNeeded();
  }

  @override
  void didUpdateWidget(PinCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fetchIfNeeded();
  }

  void _fetchIfNeeded() {
    if (!widget.pin.metadataFetched) {
      // Cards fetch lazily as they scroll into view, like the Swift app.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<LibraryStore>().ensureMetadata(widget.pin);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = widget.pin;
    final theme = Theme.of(context);
    final palette = PlinkPalette.of(context);
    final placeholderColor = palette.fill;

    Widget? media;
    if (pin.imagePath != null) {
      media = AspectRatio(
        aspectRatio: pin.imageAspectRatio.clamp(0.4, 3.0),
        child: StoredImage(pin.imagePath!),
      );
    } else if (pin.faviconPath != null) {
      media = AspectRatio(
        aspectRatio: 1.5,
        child: ColoredBox(
          color: placeholderColor,
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: 48,
                child: StoredImage(pin.faviconPath!, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
      );
    } else if (!pin.metadataFetched &&
        !context.read<LibraryStore>().isFetching(pin)) {
      // Not found yet, and not looking right now: offline, or the site
      // wouldn't say. It's tried again later.
      media = AspectRatio(
        aspectRatio: 1.5,
        child: ColoredBox(
          color: placeholderColor,
          child: Icon(Icons.link, size: 32, color: palette.tertiaryLabel),
        ),
      );
    } else if (!pin.metadataFetched) {
      media = AspectRatio(
        aspectRatio: 1.5,
        child: ColoredBox(
          color: placeholderColor,
          child: const Center(
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    if (media != null && pin.isFavorite) {
      media = Stack(
        children: [
          media,
          const Positioned(top: 8, right: 8, child: _FavoriteBadge()),
        ],
      );
    }

    return PlinkCard(
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?media,
          Padding(
            padding: const EdgeInsets.all(AppConstants.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pin.title.isNotEmpty)
                  Text(
                    pin.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                if (pin.domain.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      pin.domain,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (pin.title.isEmpty && pin.domain.isEmpty)
                  Text(
                    pin.urlString,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoriteBadge extends StatelessWidget {
  const _FavoriteBadge();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(6),
      child: Icon(
        Icons.favorite,
        size: 14,
        color: Colors.white,
        semanticLabel: 'Favorite',
      ),
    ),
  );
}
