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
import 'crafted_by.dart';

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

  /// What goes into the Excel file. All on by default; remembered.
  ExcelOptions _opts = const ExcelOptions();
  static const _kLowRed = 'excel_low_in_red';
  static const _kTotals = 'excel_daily_totals';
  static const _kGrid = 'excel_clearer_grid';
  static const _kSummary = 'excel_summary_sheet';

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
    // Each option is on unless it was explicitly turned off.
    final opts = ExcelOptions(
      lowInRed: await repo.getMeta(_kLowRed) != '0',
      dailyTotals: await repo.getMeta(_kTotals) != '0',
      clearerGrid: await repo.getMeta(_kGrid) != '0',
      summarySheet: await repo.getMeta(_kSummary) != '0',
    );
    if (!mounted) return;
    setState(() {
      _direct = direct;
      _opts = opts;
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
      helpText: 'Choose the dates to export',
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
  _Request _request() => (
        classes: _classes!.where((c) => _selected.contains(c.id)).toList(),
        from: _range.start,
        to: _range.end,
        options: _opts,
      );

  Future<List<int>> _buildFile(
      _Request req) async {
    final repo = AppScope.of(context).repo;
    final reports = await repo.reports([for (final c in req.classes) c.id],
        dayKey(req.from), dayKey(req.to));
    return buildWorkbook(reports, req.from, req.to, options: req.options);
  }

  String _fileName(
          _Request req) =>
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
      if (mounted) await showError(context, errorText(e), title: 'Could not export');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() => _run(() async {
        final req = _request();
        final backup = AppScope.of(context).backup;
        final name = _fileName(req);
        final bytes = Uint8List.fromList(await _buildFile(req));
        final String? fileUri;
        final String where;
        if (_direct) {
          fileUri = await backup.saveToFolder(name, bytes);
          where = 'Saved to ${backup.status.value.folderName ?? 'the backup folder'} as\n$name';
        } else {
          fileUri = await backup.folder.saveAs(name, _xlsxMime, bytes,
              initialFolderUri: backup.status.value.folderUri);
          if (fileUri == null) return; // cancelled
          where = 'File saved.'; // the name may have been changed in Save as
        }
        if (!mounted) return;
        // Not awaited, so the screen stops showing "busy" behind it.
        _showSaved(backup, where, fileUri);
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

  /// "Saved" dialog: where the file went, with Close and (if possible) Open.
  Future<void> _showSaved(
      BackupService backup, String where, String? fileUri) async {
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Saved'),
        content: Text(where),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Close')),
          if (fileUri != null)
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Open')),
        ],
      ),
    );
    if (open == true && fileUri != null && mounted) {
      await _open(backup, fileUri);
    }
  }

  Future<void> _open(BackupService backup, String fileUri) async {
    try {
      await backup.folder.open(fileUri, _xlsxMime);
    } catch (e) {
      if (mounted) await showError(context, errorText(e), title: 'Could not open the file');
    }
  }

  Future<void> _setOption(String key, bool v, ExcelOptions next) async {
    setState(() => _opts = next);
    await AppScope.of(context).repo.setMeta(key, v ? '1' : '0');
  }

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
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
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
                      label: const Text('Session (from 1 Jul)'),
                      onPressed: () => _quick(
                          DateTime(now.month >= 7 ? now.year : now.year - 1, 7, 1),
                          now),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('Classes', style: t.textTheme.titleSmall),
                const SizedBox(height: 8),
                if (classes.isEmpty)
                  const Text('No classes yet.')
                else ...[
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
                  // Why Download and Share are greyed out.
                  if (_selected.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: Text('Tick at least one class to export.',
                          style: t.textTheme.bodySmall
                              ?.copyWith(color: Colors.amber)),
                    ),
                ],
                const SizedBox(height: 24),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    title: const Text('Excel options'),
                    subtitle: Text(_optionsSummary()),
                    shape: const Border(),
                    children: [
                      _optionTile(
                        'Low attendance in red',
                        'Below ${lowAttendancePercent.round()}%: name and % in red',
                        _opts.lowInRed,
                        (v) => _setOption(_kLowRed, v, _with(lowInRed: v)),
                      ),
                      _optionTile(
                        'Daily totals',
                        'Present, absent and % for each day',
                        _opts.dailyTotals,
                        (v) => _setOption(_kTotals, v, _with(dailyTotals: v)),
                      ),
                      _optionTile(
                        'Clearer grid',
                        'Weekday row, borders, shaded absences, % signs',
                        _opts.clearerGrid,
                        (v) => _setOption(_kGrid, v, _with(clearerGrid: v)),
                      ),
                      _optionTile(
                        'Summary sheet',
                        'An overview sheet when exporting several classes',
                        _opts.summarySheet,
                        (v) => _setOption(_kSummary, v, _with(summarySheet: v)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: ValueListenableBuilder<BackupStatus>(
                    valueListenable: AppScope.of(context).backup.status,
                    builder: (context, st, _) => CheckboxListTile(
                      value: _direct,
                      // Fixed while exporting, so the destination can't change midway.
                      onChanged: _busy ? null : (v) => _setDirect(v ?? false),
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

typedef _Request = ({
  List<SchoolClass> classes,
  DateTime from,
  DateTime to,
  ExcelOptions options,
});

extension on _ExportScreenState {
  ExcelOptions _with({
    bool? lowInRed,
    bool? dailyTotals,
    bool? clearerGrid,
    bool? summarySheet,
  }) =>
      ExcelOptions(
        lowInRed: lowInRed ?? _opts.lowInRed,
        dailyTotals: dailyTotals ?? _opts.dailyTotals,
        clearerGrid: clearerGrid ?? _opts.clearerGrid,
        summarySheet: summarySheet ?? _opts.summarySheet,
      );

  String _optionsSummary() {
    final on = [
      _opts.lowInRed,
      _opts.dailyTotals,
      _opts.clearerGrid,
      _opts.summarySheet,
    ].where((v) => v).length;
    return on == 4 ? 'All on' : (on == 0 ? 'All off' : '$on of 4 on');
  }

  Widget _optionTile(
          String title, String subtitle, bool value, ValueChanged<bool> set) =>
      CheckboxListTile(
        value: value,
        onChanged: (v) => set(v ?? false),
        title: Text(title),
        subtitle: Text(subtitle),
        dense: true,
      );
}
