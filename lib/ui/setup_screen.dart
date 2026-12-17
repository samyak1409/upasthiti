import 'package:flutter/material.dart';

import '../services/backup.dart';
import 'common.dart';
import 'restore_prompt.dart';
import 'crafted_by.dart';

/// Shown instead of the app until a working backup folder is chosen:
/// on first launch, and again whenever the chosen folder stops working
/// (deleted, or access removed).
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.backup});

  final BackupService backup;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _choose() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await widget.backup.chooseFolder(
        onBackupFound: (found, app) =>
            askFolderBackup(context, found, app),
      );
      if (!mounted) return;
      if (picked && widget.backup.status.value.needsFolder) {
        setState(() => _error =
            'Upasthiti cannot save files in that folder. Please choose another one.');
      }
    } catch (e) {
      if (mounted) {
        // A refused restore is about the backup, not the folder.
        setState(() => _error = e is FormatException
            ? e.message
            : 'Could not use that folder. ${errorText(e)}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final lost = widget.backup.status.value.hasFolder;
    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(lost ? Icons.folder_off_outlined : Icons.folder_outlined,
                  size: 56, color: t.colorScheme.primary),
              const SizedBox(height: 24),
              Text(
                lost ? 'Backup folder not available' : 'Welcome to Upasthiti',
                style: t.textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              Text(
                lost
                    ? 'The backup folder was deleted or the app lost access to it. '
                        'Your attendance is safe in the app. Choose a backup '
                        'folder again to continue.'
                    : 'First, choose a folder where Upasthiti keeps automatic '
                        'backups of your attendance. Excel files you download '
                        'can be saved there too.\n\n'
                        'Tip: create a new folder, e.g. "Upasthiti", so all its '
                        'files stay together.',
                style: t.textTheme.bodyLarge
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant, height: 1.4),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!,
                    style: t.textTheme.bodyMedium
                        ?.copyWith(color: t.colorScheme.error)),
              ],
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                onPressed: _busy ? null : _choose,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.folder_open),
                label: const Text('Choose backup folder'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
