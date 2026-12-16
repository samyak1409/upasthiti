import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/backup.dart';
import 'common.dart';

/// Asks whether to restore a backup found in a just-chosen folder (the app
/// has no data yet), and restores it if the user agrees.
Future<void> offerFoundBackup(
    BuildContext context, BackupService backup, FoundBackup found) async {
  final when = found.createdAt == null
      ? ''
      : ' from ${DateFormat('d MMM yyyy, h:mm a').format(found.createdAt!)}';
  final what = '${found.classes} class${found.classes == 1 ? '' : 'es'}, '
      '${found.students} student${found.students == 1 ? '' : 's'}';
  final ok = await confirm(
    context,
    title: 'Restore backup?',
    message: 'This folder has a backup$when ($what).',
    action: 'Restore',
    cancel: 'Not now',
  );
  if (!ok || !context.mounted) return;
  try {
    await backup.restoreBytes(found.bytes);
  } catch (e) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore failed'),
        content: Text(errorText(e)),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
  }
}
