import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../sync/plink_sync.dart';
import '../../theme.dart';
import 'sync_page.dart';

/// Says so when this device has stopped syncing. Takes no space otherwise.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<PlinkSync>();
    final alert = sync.alert;
    if (alert == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final days = sync.daysBehind;
    final (title, detail, action) = switch (alert) {
      SyncAlert.signInAgain => (
        'Sync is off on this device',
        'Your sign-in expired. Pins you save here stay here until you '
            'sign in again.',
        'Sign In',
      ),
      SyncAlert.behind => (
        'Not synced for $days ${days == 1 ? 'day' : 'days'}',
        'Plink can’t reach your server. Is Tailscale on?',
        'Try Again',
      ),
    };
    final busy = sync.status == SyncStatus.syncing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: plinkAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.cloud_off, size: 20, color: plinkAccent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.titleSmall),
                    Text(detail, style: text.bodyMedium),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(44, 36),
                        alignment: Alignment.centerLeft,
                      ),
                      onPressed: busy
                          ? null
                          : alert == SyncAlert.signInAgain
                          ? () => openSyncPage(context)
                          : sync.syncNow,
                      child: Text(busy ? 'Trying…' : action),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Hide for a day',
                icon: const Icon(Icons.close, size: 18),
                onPressed: sync.snoozeAlert,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
