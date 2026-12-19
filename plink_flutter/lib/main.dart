import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'data/library_store.dart';
import 'data/picture_filler.dart';
import 'data/share_inbox.dart';
import 'models/pin.dart';
import 'sync/plink_sync.dart';
import 'theme.dart';
import 'ui/boards/board_picker_dialog.dart';
import 'ui/app_shell.dart';
import 'ui/pins/pin_detail_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final supportDir = await getApplicationSupportDirectory();
  final store = await LibraryStore.open(supportDir.path);
  final sync = PlinkSync(
    library: store,
    settings: DeviceSyncSettingsStore(supportDir.path),
  );
  final filler = PictureFiller(store);
  runApp(PlinkApp(store: store, sync: sync, filler: filler));
  // Pins saved from other apps' share sheets: the iOS and macOS share
  // extensions' inbox, and Android share intents.
  unawaited(ShareInbox(store, onAlreadySaved: _sayAlreadySaved).start());
  unawaited(
    AndroidShares(
      store,
      onSaved: _offerBoard,
      onAlreadySaved: _sayAlreadySaved,
    ).start(),
  );
  // In the background: the app works from its local copy while offline.
  unawaited(sync.init());
  filler.start();
}

final _navigatorKey = GlobalKey<NavigatorState>();
final _messengerKey = GlobalKey<ScaffoldMessengerState>();

/// After a share is saved: confirm it, with a shortcut to file it.
void _offerBoard(Pin pin) {
  _messengerKey.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: const Text('Saved to Plink'),
        behavior: SnackBarBehavior.floating,
        persist: false,
        action: SnackBarAction(
          label: 'Add to Board',
          onPressed: () {
            final context = _navigatorKey.currentContext;
            if (context != null) showBoardPicker(context, pin);
          },
        ),
      ),
    );
}

/// After sharing links that were already saved: say why there's no new pin.
void _sayAlreadySaved(List<Pin> pins) {
  final one = pins.length == 1 ? pins.single : null;
  _messengerKey.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          one != null
              ? 'Already in Plink'
              : '${pins.length} links were already in Plink',
        ),
        behavior: SnackBarBehavior.floating,
        persist: false,
        action: one == null
            ? null
            : SnackBarAction(
                label: 'Open',
                onPressed: () => _navigatorKey.currentState?.push(
                  MaterialPageRoute(
                    builder: (_) => PinDetailPage(pinId: one.id),
                  ),
                ),
              ),
      ),
    );
}

class PlinkApp extends StatelessWidget {
  const PlinkApp({
    super.key,
    required this.store,
    required this.sync,
    required this.filler,
  });

  final LibraryStore store;
  final PlinkSync sync;
  final PictureFiller filler;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: sync),
        ChangeNotifierProvider.value(value: filler),
      ],
      child: MaterialApp(
        title: 'Plink',
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _messengerKey,
        debugShowCheckedModeBanner: false,
        theme: plinkTheme(Brightness.light),
        darkTheme: plinkTheme(Brightness.dark),
        home: const AppShell(),
      ),
    );
  }
}
