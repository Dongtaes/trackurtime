import 'package:flutter/material.dart';

import '../../../app/sync_config.dart';
import 'sync_section.dart';

/// The one settings screen there is, so far: sync. The
/// [syncIsConfigured] gate lives here rather than in [SyncSection] so that
/// widget can be pumped on its own in tests without ever touching
/// `Supabase.instance`.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 24),
          Text('Sync', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (syncIsConfigured)
            const SyncSection()
          else
            const _NotConfigured(),
        ],
      ),
    );
  }
}

/// Shown in a build made without `--dart-define`d Supabase credentials.
/// Sync is simply absent, not broken — tracking, reporting and export are
/// all unaffected, which is the whole point of local-first.
class _NotConfigured extends StatelessWidget {
  const _NotConfigured();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'This build was made without sync credentials, so sync is not '
          'available. Tracking, reports and export all work as normal.',
        ),
      ),
    );
  }
}
