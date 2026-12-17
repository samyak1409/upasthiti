import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/dates.dart';
import '../services/backup.dart';
import 'common.dart';
import 'restore_prompt.dart';
import 'theme.dart';
import 'crafted_by.dart';

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final backup = AppScope.of(context).backup;
    final t = Theme.of(context);
    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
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
                        ok ? Icons.check_circle : Icons.warning_amber_rounded,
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
                        await backup.chooseFolder(
                          onBackupFound: (found) =>
                              offerFoundBackup(context, backup, found),
                        );
                      }),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: s.running
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.save_outlined),
                      title: const Text('Back up now'),
                      enabled: !s.running,
                      onTap: () async {
                        if (!await backup.hasData()) {
                          if (context.mounted) {
                            showMessage(context, 'Nothing to back up yet.');
                          }
                          return;
                        }
                        final done = await backup.backupNow();
                        if (!context.mounted) return;
                        if (done) {
                          showMessage(context, 'Backed up');
                        } else {
                          await showError(
                              context,
                              (backup.status.value.lastError ?? 'Please try again.')
                                  .replaceFirst('Last backup failed: ', ''),
                              title: 'Backup failed');
                        }
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.share_outlined),
                      title: const Text('Share latest backup'),
                      subtitle: const Text(
                          'Send a copy to Google Drive, WhatsApp, email…'),
                      onTap: () => _share(context),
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
                'Backups from the last $keepBackups days with changes are kept.\n'
                '• The folder is on this phone. To be safe even if the phone '
                'is lost, use "Share latest backup" now and then to send a '
                'copy to Google Drive or email.\n'
                '• Before a restore, the data in the app is saved there as '
                '"upasthiti-before-restore-….json", in case the wrong file '
                'was picked.\n'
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

  /// Shares a backup of the current data (always fresh, not a stale file).
  Future<void> _share(BuildContext context) async {
    final repo = AppScope.of(context).repo;
    try {
      if (!await AppScope.of(context).backup.hasData()) {
        if (context.mounted) showMessage(context, 'Nothing to back up yet.');
        return;
      }
      final bytes = await encodeBackup(repo);
      final dir = Directory('${(await getTemporaryDirectory()).path}/share');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final file = File('${dir.path}/${backupFileName(today())}');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'application/json')],
        subject: 'Upasthiti backup ${mediumDay(today())}',
      ));
    } catch (e) {
      if (context.mounted) {
        await showError(context, errorText(e), title: 'Could not share backup');
      }
    }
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
        await showError(context, errorText(e), title: 'Restore failed');
      }
    }
  }
}
