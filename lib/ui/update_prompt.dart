import 'package:flutter/material.dart';

import '../services/updater.dart';
import 'common.dart';

bool _open = false;

/// Tests end with the dialog still open; this lets the next one start clean.
@visibleForTesting
void resetUpdatePrompt() => _open = false;

/// Checks GitHub for a newer version and, if there is one, offers it.
///
/// Automatic checks ([manual] false) stay silent when offline or up to date.
/// "Later" is offered until 24 hours after the first skip; after that the
/// dialog can only be closed by updating, or by "Later" once Update has been
/// tried (so a failing install never locks the teacher out).
Future<void> checkForUpdate(BuildContext context, UpdateService updates,
    {bool manual = false}) async {
  if (_open) return;
  Release? release;
  try {
    release = await updates.check();
  } catch (_) {
    if (manual && context.mounted) {
      await showError(context,
          'Could not check for updates. Check the internet connection and try again.');
    }
    return;
  }
  if (!context.mounted) return;
  if (release == null) {
    if (manual) {
      final v = await updates.installedVersion();
      if (context.mounted) showMessage(context, 'You have the latest version (${shortVersion(v)}).');
    }
    return;
  }
  final canSkip = await updates.canSkip();
  if (!context.mounted || _open) return;
  _open = true;
  try {
    final later = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(
          updates: updates, release: release!, canSkip: canSkip),
    );
    if (later == true) await updates.skip();
  } finally {
    _open = false;
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(
      {required this.updates, required this.release, required this.canSkip});

  final UpdateService updates;
  final Release release;
  final bool canSkip;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress; // non-null while downloading
  String? _error;

  /// Set once Update was tried. Android doesn't say whether its installer
  /// failed (e.g. storage full) or was cancelled, so from then on "Later" is
  /// offered even after 24 hours: a failing update never locks the teacher
  /// out of attendance.
  bool _tried = false;

  Future<void> _update() async {
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      await widget.updates.downloadAndInstall(
          widget.release, (p) => mounted ? setState(() => _progress = p) : null);
    } on InstallNotAllowed {
      _error = 'Allow "Install unknown apps" for Upasthiti, then tap Update again.';
    } on InstallFailed {
      _error = 'Could not open the installer. Tap Update to try again.';
    } on ChecksumMismatch {
      _error = 'The download was damaged. Tap Update to try again.';
    } catch (_) {
      _error = 'Download failed. Check the internet connection and try again.';
    }
    // The dialog stays: if the install is cancelled, Update is still here.
    if (mounted) {
      setState(() {
        _progress = null;
        _tried = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _progress != null;
    final notes = widget.release.notes;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('Update available (version ${shortVersion(widget.release.version)})'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.canSkip
                  ? 'A new version of Upasthiti is ready. Your data stays as it is.'
                  : 'Please update to keep using Upasthiti. Your data stays as it is.'),
              if (notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text("What's new", style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(notes),
              ],
              if (busy) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress == 0 ? null : _progress),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
        actions: [
          if (widget.canSkip || _tried)
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context, true),
                child: const Text('Later')),
          FilledButton(
              onPressed: busy ? null : _update, child: const Text('Update')),
        ],
      ),
    );
  }
}
