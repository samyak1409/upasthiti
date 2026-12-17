import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/backup.dart';
import 'common.dart';

String _day(DateTime d) => DateFormat('d MMM yyyy').format(d);

/// "last attendance 30 Nov 2026" or "no attendance yet".
String _lastAttendance(BackupSummary s) => s.lastAttendance == null
    ? 'no attendance yet'
    : 'last attendance ${_day(s.lastAttendance!)}';

String _saved(FoundBackup found) => found.createdAt == null
    ? ''
    : ', last saved ${DateFormat('d MMM yyyy').format(found.createdAt!)}';

String _what(BackupSummary s) =>
    '${s.classes} class${s.classes == 1 ? '' : 'es'}, '
    '${s.students} student${s.students == 1 ? '' : 's'}';

/// A just-chosen folder already holds a backup. Asks what to do with it:
/// - app empty ([app] null): restore it, or delete it and start fresh
///   (after a second confirmation). There is no "not now": leaving it
///   would let the first new backup replace it.
/// - app has data: replace the backup with the app's data, replace the
///   app's data with the backup, or cancel (choose another folder).
/// Returns null for cancel.
Future<FolderBackupChoice?> askFolderBackup(
    BuildContext context, FoundBackup found, BackupSummary? app) async {
  if (app != null) {
    return showDialog<FolderBackupChoice>(
      context: context,
      builder: (context) => _ChoiceDialog(
        title: 'This folder already has a backup',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (found.createdAt != null) ...[
              Text('Backup last saved '
                  '${DateFormat('d MMM yyyy, h:mm a').format(found.createdAt!)}.'),
              const SizedBox(height: 12),
            ],
            BackupComparison(app: app, file: found.summary, choice: true),
            const SizedBox(height: 16),
            const Text('Which data do you want to keep? The other will be '
                'replaced.'),
          ],
        ),
        choices: const [
          (FolderBackupChoice.replaceBackup, "Keep current app data", false),
          (FolderBackupChoice.restore, "Keep backup data", true),
        ],
        cancel: 'Cancel',
      ),
    );
  }
  while (true) {
    if (!context.mounted) return null;
    final choice = await showDialog<FolderBackupChoice>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: _ChoiceDialog(
          title: 'Backup found',
          content: Text('This folder has a backup '
              '(${_what(found.summary)}, ${_lastAttendance(found.summary)}'
              '${_saved(found)}).'),
          choices: const [
            (FolderBackupChoice.restore, 'Restore it', false),
            (FolderBackupChoice.deleteAndStartFresh,
                'Delete it and start fresh', true),
          ],
        ),
      ),
    );
    if (choice != FolderBackupChoice.deleteAndStartFresh) return choice;
    if (!context.mounted) return null;
    final sure = await confirm(context,
        title: 'Delete this backup?',
        message: 'The backup (${_what(found.summary)}) will be deleted from '
            'the folder. This cannot be undone.',
        action: 'Delete',
        destructive: true);
    if (sure) return choice;
  }
}

/// Confirms restoring [file] over the app's data, showing both side by
/// side and a warning if the file looks older or smaller. Returns true to
/// restore.
Future<bool> confirmRestore(
    BuildContext context, FoundBackup file, BackupSummary app) {
  if (app.isEmpty) {
    return confirm(context,
        title: 'Restore this backup?',
        message: 'It has ${_what(file.summary)}, '
            '${_lastAttendance(file.summary)}${_saved(file)}.',
        action: 'Restore');
  }
  return showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        title: const Text('Replace app data?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Everything in the app will be replaced by this '
                  'file. This cannot be undone.'),
              const SizedBox(height: 12),
              BackupComparison(app: app, file: file.summary),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace app data'),
          ),
        ],
      );
    },
  ).then((v) => v ?? false);
}

/// "App" vs "Backup", with a red warning when the backup
/// is older or holds less.
class BackupComparison extends StatelessWidget {
  const BackupComparison(
      {super.key, required this.app, required this.file, this.choice = false});

  final BackupSummary app;
  final BackupSummary file;

  /// The user still chooses which data to keep (folder dialog), so the
  /// loss only happens if they keep the backup: say so.
  final bool choice;

  static String _cell(DateTime? d) => d == null ? 'Not yet' : _day(d);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final head = t.textTheme.labelMedium
        ?.copyWith(color: t.colorScheme.onSurfaceVariant);
    TableRow row(String label, String a, String b, {TextStyle? style}) =>
        TableRow(children: [
          for (final (i, x) in [label, a, b].indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(x,
                  style: i == 0 ? head : style,
                  textAlign: i == 0 ? TextAlign.start : TextAlign.end),
            ),
        ]);
    final loses = file.losesDataComparedTo(app);
    // One specific sentence for the main way the backup has less.
    final String warning;
    String cap(String s) => s[0].toUpperCase() + s.substring(1);
    final ifKept = choice ? 'If you keep it, ' : '';
    if (app.lastAttendance != null && file.lastAttendance == null) {
      warning = 'This backup has no attendance. '
          '${cap('${ifKept}all attendance in the app will be lost.')}';
    } else if (app.lastAttendance != null &&
        file.lastAttendance!.isBefore(app.lastAttendance!)) {
      warning = 'This backup is older. ${cap('${ifKept}attendance after '
          '${_day(file.lastAttendance!)} will be lost.')}';
    } else {
      warning = 'This backup has fewer classes or students than the app.';
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Table(
          columnWidths: const {0: FlexColumnWidth(1.3)},
          children: [
            row('', 'App', 'Backup', style: head),
            row('Classes', '${app.classes}', '${file.classes}'),
            row('Students', '${app.students}', '${file.students}'),
            row('Last attendance', _cell(app.lastAttendance),
                _cell(file.lastAttendance)),
          ],
        ),
        if (loses) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: t.colorScheme.error, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(warning,
                    style: TextStyle(
                        color: t.colorScheme.error,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A dialog whose choices are stacked full-width buttons (they are long).
class _ChoiceDialog extends StatelessWidget {
  const _ChoiceDialog({
    required this.title,
    required this.content,
    required this.choices,
    this.cancel,
  });

  final String title;
  final Widget content;

  /// (value, label, destructive)
  final List<(FolderBackupChoice, String, bool)> choices;
  final String? cancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Buttons live inside the scrolling area, so the dialog still fits
    // with very large text on a small screen.
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 8,
            children: [
              for (final (value, label, destructive) in choices)
                FilledButton(
                  style: destructive
                      ? FilledButton.styleFrom(
                          backgroundColor: scheme.error,
                          foregroundColor: scheme.onError)
                      : null,
                  onPressed: () => Navigator.pop(context, value),
                  child: Text(label, textAlign: TextAlign.center),
                ),
              if (cancel != null)
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(cancel!)),
            ],
          ),
        ],
      ),
    );
  }
}
