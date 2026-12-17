import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/repository.dart';

/// Loads data from the repository and reloads it whenever data changes.
/// Keeps showing the previous result while reloading, so there is no flicker.
class RepoBuilder<T> extends StatefulWidget {
  const RepoBuilder({super.key, required this.load, required this.builder});

  final Future<T> Function(Repository repo) load;
  final Widget Function(BuildContext context, T data) builder;

  @override
  State<RepoBuilder<T>> createState() => _RepoBuilderState<T>();
}

class _RepoBuilderState<T> extends State<RepoBuilder<T>> {
  Repository? _repo;
  T? _data;
  bool _loaded = false;
  Object? _error;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = AppScope.of(context).repo;
    if (repo != _repo) {
      _repo?.removeListener(_reload);
      _repo = repo..addListener(_reload);
      _reload();
    }
  }

  @override
  void didUpdateWidget(covariant RepoBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reload();
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    try {
      final data = await widget.load(_repo!);
      if (!mounted || gen != _generation) return;
      setState(() {
        _data = data;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _repo?.removeListener(_reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && !_loaded) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text("Couldn't load this. Please go back and try again.",
              textAlign: TextAlign.center),
        ),
      );
    }
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return widget.builder(context, _data as T);
  }
}

/// Asks for one line of text. Returns the trimmed text, or null if cancelled.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String action = 'Save',
  String? Function(String text)? validate,
  String? message,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _TextDialog(
        title: title,
        label: label,
        initial: initial,
        action: action,
        validate: validate,
        message: message),
  );
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.action,
    this.validate,
    this.message,
  });

  final String title, label, initial, action;

  /// Shown above the box (e.g. why the dialog opened).
  final String? message;

  /// Returns an error to show under the field (and block saving), or null.
  final String? Function(String text)? validate;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final TextEditingController _c =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String? get _error =>
      _c.text.trim().isEmpty ? null : widget.validate?.call(_c.text);

  bool get _canSubmit => _c.text.trim().isNotEmpty && _error == null;

  void _submit() {
    if (!_canSubmit) return;
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true, // fits with very large text and the keyboard open
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.message != null) ...[
            Text(widget.message!),
            const SizedBox(height: 8),
          ],
          ListenableBuilder(
            listenable: _c,
            builder: (context, _) => TextField(
              controller: _c,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: widget.label,
                errorText: _error,
                errorMaxLines: 2,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ListenableBuilder(
          listenable: _c,
          builder: (context, _) => FilledButton(
            onPressed: _canSubmit ? _submit : null,
            child: Text(widget.action),
          ),
        ),
      ],
    );
  }
}

/// Yes/no confirmation. Returns true only if confirmed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
  Color? actionColor,
  String cancel = 'Cancel',
}) async {
  final scheme = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(cancel)),
        FilledButton(
          style: actionColor != null
              ? FilledButton.styleFrom(
                  backgroundColor: actionColor,
                  foregroundColor: const Color(0xFF0E0F12))
              : destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError)
                  : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// A short success or info message at the bottom that closes by itself.
/// Anything that failed uses [showError] (a dialog) instead.
void showMessage(BuildContext context, String text) {
  final m = ScaffoldMessenger.of(context);
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(
    content: Text(text),
    persist: false,
    duration: const Duration(seconds: 3),
  ));
}

/// Shows that something failed, as a dialog with OK, so it can't vanish
/// before it is read (snack bars are only for successes and info).
/// While one error dialog is open, further ones are ignored, so repeated
/// failures (e.g. several taps while storage is failing) never stack up.
Future<void> showError(BuildContext context, String message,
    {String? title}) async {
  if (_errorShowing) return;
  _errorShowing = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: title == null ? null : Text(title),
        content: Text(message),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
  } finally {
    _errorShowing = false;
  }
}

bool _errorShowing = false;

/// Runs [work], showing any error in a dialog instead of crashing.
Future<void> guard(BuildContext context, Future<void> Function() work) async {
  try {
    await work();
  } catch (e) {
    if (!context.mounted) return;
    // Same form as a failed mark: title, then the reason (rule messages,
    // e.g. roll numbers, are complete sentences on their own).
    await showError(context, errorText(e), title: 'Could not save');
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: t.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: t.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            if (action != null) ...[const SizedBox(height: 24), action!],
          ],
        ),
      ),
    );
  }
}

/// A short, human message for an error (no technical exception dumps).
String errorText(Object e) {
  if (e is FormatException) return e.message;
  if (e is PlatformException && (e.message ?? '').isNotEmpty) return e.message!;
  return 'Please try again.';
}
