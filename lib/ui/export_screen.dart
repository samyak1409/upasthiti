import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/dates.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/backup.dart';
import '../services/excel_export.dart';
import 'common.dart';

/// Pick classes and a date range, get an Excel file to share or save.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  // Default: this month so far.
  DateTimeRange _range = DateTimeRange(
    start: DateTime(today().year, today().month, 1),
    end: today(),
  );
  List<SchoolClass>? _classes;
  final Set<int> _selected = {};
  bool _busy = false;

  /// Skip the "Save as" screen and save straight into the backup folder.
  /// Remembered between exports.
  bool _direct = true;
  static const _kDirect = 'export_save_direct';
  static const _xlsxMime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_classes == null) _loadClasses(AppScope.of(context).repo);
  }

  Future<void> _loadClasses(Repository repo) async {
    final active = await repo.classes();
    final archived = await repo.classes(archived: true);
    // On by default; only an explicit untick turns it off.
    final direct = await repo.getMeta(_kDirect) != '0';
    if (!mounted) return;
    setState(() {
      _direct = direct;
      _classes = [...active, ...archived];
      _selected.addAll(active.map((c) => c.id));
    });
  }

  Future<void> _pickRange() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: firstDay,
      lastDate: today(),
      initialDateRange: _range,
      helpText: 'Export attendance from – to',
    );
    if (r != null) {
      setState(() => _range = DateTimeRange(
          start: dateOnly(r.start), end: dateOnly(r.end)));
    }
  }

  void _quick(DateTime start, DateTime end) =>
      setState(() => _range = DateTimeRange(start: start, end: end));

  /// Everything an export needs, fixed at the moment of the tap, so
  /// changing the selection during a slow export can't mix two requests.
  ({List<SchoolClass> classes, DateTime from, DateTime to}) _request() => (
        classes: _classes!.where((c) => _selected.contains(c.id)).toList(),
        from: _range.start,
        to: _range.end,
      );

  Future<List<int>> _buildFile(
      ({List<SchoolClass> classes, DateTime from, DateTime to}) req) async {
    final repo = AppScope.of(context).repo;
    final reports = await repo.reports([for (final c in req.classes) c.id],
        dayKey(req.from), dayKey(req.to));
    return buildWorkbook(reports, req.from, req.to);
  }

  String _fileName(
          ({List<SchoolClass> classes, DateTime from, DateTime to}) req) =>
      exportFileName(req.from, req.to, [
        for (final c in req.classes)
          (id: c.id, name: c.name, archived: c.archived),
      ]);

  Future<void> _run(Future<void> Function() work) async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (e) {
      if (mounted) showMessage(context, 'Export failed. ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() => _run(() async {
        final req = _request();
        final backup = AppScope.of(context).backup;
        final name = _fileName(req);
        final bytes = Uint8List.fromList(await _buildFile(req));
        if (_direct) {
          await backup.saveToFolder(name, bytes);
          if (mounted) {
            showMessage(context,
                'Saved to ${backup.status.value.folderName ?? 'backup folder'}: $name');
          }
        } else {
          final saved = await backup.folder.saveAs(name, _xlsxMime, bytes,
              initialFolderUri: backup.status.value.folderUri);
          if (saved && mounted) showMessage(context, 'Saved $name');
        }
      });

  Future<void> _share() => _run(() async {
        final req = _request();
        final bytes = await _buildFile(req);
        final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
        if (await dir.exists()) await dir.delete(recursive: true);
        await dir.create(recursive: true);
        final file = File('${dir.path}/${_fileName(req)}');
        await file.writeAsBytes(bytes, flush: true);
        await SharePlus.instance.share(ShareParams(
          files: [XFile(file.path, mimeType: _xlsxMime)],
          subject: 'Attendance ${mediumDay(req.from)} to ${mediumDay(req.to)}',
        ));
      });

  Future<void> _setDirect(bool v) async {
    setState(() => _direct = v);
    await AppScope.of(context).repo.setMeta(_kDirect, v ? '1' : '0');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final now = today();
    final classes = _classes;
    return Scaffold(
      appBar: AppBar(title: const Text('Export to Excel')),
      body: classes == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text('Period', style: t.textTheme.titleSmall),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.date_range),
                    title: Text(
                        '${mediumDay(_range.start)}  →  ${mediumDay(_range.end)}'),
                    subtitle: Text(
                        '${_dayCount(_range)} days · tap to change'),
                    onTap: _pickRange,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      label: const Text('This month'),
                      onPressed: () =>
                          _quick(DateTime(now.year, now.month, 1), now),
                    ),
                    ActionChip(
                      label: const Text('Last month'),
                      onPressed: () => _quick(
                          DateTime(now.year, now.month - 1, 1),
                          DateTime(now.year, now.month, 0)),
                    ),
                    ActionChip(
                      label: const Text('Session (from 1 Apr)'),
                      onPressed: () => _quick(
                          DateTime(now.month >= 4 ? now.year : now.year - 1, 4, 1),
                          now),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('Classes', style: t.textTheme.titleSmall),
                const SizedBox(height: 8),
                if (classes.isEmpty)
                  const Text('No classes yet.')
                else
                  Card(
                    child: Column(
                      children: [
                        for (final c in classes)
                          CheckboxListTile(
                            value: _selected.contains(c.id),
                            title: Text(c.name),
                            subtitle: c.archived ? const Text('Archived') : null,
                            onChanged: (v) => setState(() => v == true
                                ? _selected.add(c.id)
                                : _selected.remove(c.id)),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
                Card(
                  child: ValueListenableBuilder<BackupStatus>(
                    valueListenable: AppScope.of(context).backup.status,
                    builder: (context, st, _) => CheckboxListTile(
                      value: _direct,
                      onChanged: (v) => _setDirect(v ?? false),
                      title: const Text('Save directly to backup folder'),
                      subtitle: Text(_direct
                          ? 'Saves to "${st.folderName ?? 'backup folder'}" without asking'
                          : 'Off: you choose where to save each time'),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy || _selected.isEmpty ? null : _download,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.file_download_outlined),
                  label: const Text('Download Excel'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy || _selected.isEmpty ? null : _share,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share'),
                ),
                const SizedBox(height: 12),
                Text(
                  'One sheet per class: students in rows, dates in columns '
                  '(P / A), with totals and percentage. Only days on which '
                  'attendance was taken are included.',
                  style: t.textTheme.bodySmall
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
    );
  }
}

/// Number of calendar days in [r], inclusive. Counted in UTC so a day that
/// is 23 or 25 hours long (daylight saving) can't make it off by one.
int _dayCount(DateTimeRange r) =>
    DateTime.utc(r.end.year, r.end.month, r.end.day)
        .difference(DateTime.utc(r.start.year, r.start.month, r.start.day))
        .inDays +
    1;
