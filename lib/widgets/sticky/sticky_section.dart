import 'package:flutter/material.dart';

import '../../services/sticky/sticky_sync_service.dart';
import '../settings/settings_headings.dart';

/// Settings section for the Sticky: sync now and what the last sync did.
class StickySection extends StatelessWidget {
  const StickySection({super.key, required this.sync});

  final StickySyncService sync;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final theme = Theme.of(context);
        final busy = sync.phase != StickySyncPhase.idle;
        final report = sync.lastReport;
        final status = switch (sync.phase) {
          StickySyncPhase.connecting => 'Looking for the Sticky…',
          StickySyncPhase.syncing => 'Syncing…',
          StickySyncPhase.idle => null,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SettingsHeading('Sticky'),
            const SizedBox(height: 4),
            Text(
              'Syncs activity switches and goal ticks made on your Sticky with Lifestring and your Obsidian daily notes.',
              style: theme.textTheme.bodySmall,
            ),
            if (sync.vault case final vault?) ...[
              const SizedBox(height: 8),
              ListenableBuilder(
                listenable: vault,
                builder: (context, _) => ListTile(
                  key: const Key('sticky-vault'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_open),
                  title: const Text('Obsidian vault'),
                  subtitle: Text(
                    vault.name ?? 'Not chosen: goals stay empty and ticks wait',
                  ),
                  trailing: TextButton(
                    onPressed: vault.choose,
                    child: Text(vault.name == null ? 'Choose' : 'Change'),
                  ),
                ),
              ),
            ],
            if (sync.background case final background?)
              ListenableBuilder(
                listenable: background,
                builder: (context, _) => SwitchListTile(
                  key: const Key('sticky-background'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sync automatically'),
                  subtitle: const Text(
                    'When you open Lifestring and twice a day, if your Sticky is in range. Pair once with Sync now first.',
                  ),
                  value: background.enabled,
                  onChanged: background.setEnabled,
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('sticky-sync-now'),
              onPressed: busy ? null : sync.syncNow,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync),
              label: Text(busy ? status! : 'Sync now'),
            ),
            if (sync.lastError case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                key: const Key('sticky-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (report != null && !busy) ...[
              const SizedBox(height: 8),
              Text(
                'Last sync: ${report.summary}',
                key: const Key('sticky-report'),
              ),
              for (final line in report.skipped)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Skipped: $line',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}
