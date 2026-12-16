import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app.dart';
import '../services/backup.dart';
import 'common.dart';
import 'theme.dart';

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final backup = AppScope.of(context).backup;
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Backup')),
      body: ValueListenableBuilder<BackupStatus>(
        valueListenable: backup.status,
        builder: (context, s, _) {
          final ok = s.hasFolder && s.lastError == null;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Icon(
                        ok ? Icons.cloud_done : Icons.warning_amber_rounded,
                        size: 36,
                        color: ok ? presentColor : Colors.amber,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              !s.hasFolder
                                  ? 'Automatic backup is off'
                                  : s.lastError != null
                                      ? 'Backup needs attention'
                                      : 'Automatic backup is on',
                              style: t.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.lastBackupAt == null
                                  ? 'No backup yet'
                                  : 'Last backup: ${DateFormat('d MMM yyyy, h:mm a').format(s.lastBackupAt!)}',
                              style: t.textTheme.bodySmall,
                            ),
                            if (s.lastError != null) ...[
                              const SizedBox(height: 4),
                              Text(s.lastError!,
                                  style: t.textTheme.bodySmall
                                      ?.copyWith(color: t.colorScheme.error)),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(s.hasFolder
                          ? 'Backup folder: ${s.folderName ?? 'not accessible'}'
                          : 'Choose backup folder'),
                      subtitle: Text(s.hasFolder
                          ? 'Tap to change'
                          : 'Pick it once. Backups then happen by themselves.'),
                      onTap: () => guard(context, () async {
                        await backup.chooseFolder();
                      }),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: s.running
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.backup_outlined),
                      title: const Text('Back up now'),
                      enabled: !s.running,
                      onTap: () async {
                        final done = await backup.backupNow();
                        if (context.mounted) {
                          showMessage(
                              context,
                              done
                                  ? (s.hasFolder
                                      ? 'Backed up'
                                      : 'Saved on this phone only. Choose a folder to keep a copy outside the app.')
                                  : 'Backup failed. ${backup.status.value.lastError ?? ''}');
                        }
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.restore),
                      title: const Text('Restore from backup file'),
                      subtitle: const Text('Replaces all data in the app'),
                      onTap: () => _restore(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'How it works\n'
                '• After every change, the app saves a backup file named '
                '"upasthiti-backup-<date>.json" into the folder you chose. '
                'The last $keepBackups days are kept.\n'
                '• Choose a folder that is synced to Google Drive (or any '
                'folder you copy off the phone now and then), so the data '
                'survives even if the phone is lost.\n'
                '• Files in that folder are not deleted if the app is '
                'uninstalled. To move to a new phone, install the app and '
                'use "Restore from backup file".',
                style: t.textTheme.bodySmall
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant, height: 1.5),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _restore(BuildContext context) async {
    final backup = AppScope.of(context).backup;
    final ok = await confirm(context,
        title: 'Restore from a backup?',
        message: 'All classes, students and attendance currently in the app '
            'will be replaced by the backup you pick.',
        action: 'Pick file',
        destructive: true);
    if (!ok || !context.mounted) return;
    try {
      final restored = await backup.restoreFromPickedFile();
      if (restored && context.mounted) {
        showMessage(context, 'Restored successfully');
      }
    } catch (e) {
      if (context.mounted) {
        showMessage(context,
            e is FormatException ? e.message : 'Restore failed: $e');
      }
    }
  }
}
