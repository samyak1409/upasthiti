import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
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

  /// The limit pill, measured so its menu can be exactly as wide.
  final _pillKey = GlobalKey();
  double _pillWidth = 0;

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
  static const _kLowPercent = 'excel_low_percent';

  /// Month the school session starts (1st of it), for the "Session" pick.
  /// July by default; remembered.
  int _sessionMonth = 7;

  /// The Period was set by tapping the Session chip (and not changed since),
  /// so changing the session month should move it too.
  bool _sessionPicked = false;
  static const _kSessionMonth = 'session_start_month';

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
      lowPercent: _validPercent(await repo.getMeta(_kLowPercent)) ??
          defaultLowPercent,
    );
    final month = int.tryParse(await repo.getMeta(_kSessionMonth) ?? '');
    if (!mounted) return;
    setState(() {
      if (month != null && month >= 1 && month <= 12) _sessionMonth = month;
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
      setState(() {
        _range = DateTimeRange(start: dateOnly(r.start), end: dateOnly(r.end));
        _sessionPicked = false;
      });
    }
  }

  void _quick(DateTime start, DateTime end, {bool session = false}) =>
      setState(() {
        _range = DateTimeRange(start: start, end: end);
        _sessionPicked = session;
      });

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

  List<({int id, String name, bool archived})> _named(_Request req) => [
        for (final c in req.classes)
          (id: c.id, name: c.name, archived: c.archived),
      ];

  String _fileName(_Request req) =>
      exportFileName(req.from, req.to, _named(req));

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
          subject: exportSubject(req.from, req.to, _named(req)),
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

  Future<void> _setLowPercent(int v) async {
    setState(() => _opts = _with(lowPercent: v));
    await AppScope.of(context).repo.setMeta(_kLowPercent, '$v');
  }

  Future<void> _changeSessionMonth() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Session starts on'),
        children: [
          for (var m = 1; m <= 12; m++)
            ListTile(
              title: Text('1 ${_monthName(m)}'),
              selected: m == _sessionMonth,
              trailing: m == _sessionMonth ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, m),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final repo = AppScope.of(context).repo;
    final now = today();
    // Only if the Session chip set the Period: dates chosen any other way
    // are left alone, even if they happen to match the session.
    setState(() {
      _sessionMonth = picked;
      if (_sessionPicked) {
        _range = DateTimeRange(start: sessionStart(now, picked), end: now);
      }
    });
    await repo.setMeta(_kSessionMonth, '$picked');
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
                    // Tap: pick the session. Pencil: change its start month.
                    InputChip(
                      label: Text('Session (from 1 ${_monthName(_sessionMonth)})'),
                      onPressed: () =>
                          _quick(sessionStart(now, _sessionMonth), now, session: true),
                      deleteIcon: const Icon(Icons.edit_outlined, size: 18),
                      deleteButtonTooltipMessage: 'Change session start',
                      onDeleted: _changeSessionMonth,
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
                      ListTile(
                        dense: true,
                        title: const Text('Low attendance limit'),
                        subtitle: const Text('Below this counts as low'),
                        // A small outlined pill; tapping it opens a rounded
                        // menu just below it, exactly as wide as the pill,
                        // with a tick after the current value.
                        trailing: MenuAnchor(
                          alignmentOffset: const Offset(0, 4),
                          style: MenuStyle(
                            backgroundColor: WidgetStatePropertyAll(
                                t.colorScheme.surfaceContainerHigh),
                            elevation: const WidgetStatePropertyAll(3),
                            shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12))),
                            padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(vertical: 6)),
                            // As wide as the pill; wider only if a large
                            // phone font needs it (never cut off).
                            minimumSize:
                                WidgetStatePropertyAll(Size(_pillWidth, 0)),
                          ),
                          menuChildren: [
                            for (final p in lowPercentChoices)
                              MenuItemButton(
                                onPressed: () => _setLowPercent(p),
                                style: const ButtonStyle(
                                  padding: WidgetStatePropertyAll(
                                      EdgeInsets.symmetric(horizontal: 10)),
                                  minimumSize:
                                      WidgetStatePropertyAll(Size(0, 44)),
                                ),
                                // Value, then a tick on the current one; kept
                                // narrow enough to fit the pill's width.
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('$p%',
                                        style: p == _opts.lowPercent
                                            ? TextStyle(
                                                color: t.colorScheme.primary,
                                                fontWeight: FontWeight.w600)
                                            : null),
                                    const SizedBox(width: 4),
                                    SizedBox(
                                      width: 18,
                                      child: p == _opts.lowPercent
                                          ? Icon(Icons.check,
                                              size: 18,
                                              color: t.colorScheme.primary)
                                          : null,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          builder: (context, menu, _) => InkWell(
                            key: _pillKey,
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              if (menu.isOpen) return menu.close();
                              final box = _pillKey.currentContext
                                  ?.findRenderObject() as RenderBox?;
                              if (box != null) {
                                setState(() => _pillWidth = box.size.width);
                              }
                              menu.open();
                            },
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                              decoration: BoxDecoration(
                                border: Border.all(
                                    color: t.colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${_opts.lowPercent}%',
                                      style: t.textTheme.titleSmall),
                                  const Icon(Icons.arrow_drop_down),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      _optionTile(
                        'Low attendance in red',
                        'Below ${_opts.lowPercent}%: name and % in red',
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

/// A stored limit if it is one of [lowPercentChoices], else null.
int? _validPercent(String? text) {
  final v = int.tryParse(text?.trim() ?? '');
  return lowPercentChoices.contains(v) ? v : null;
}

String _monthName(int m) => DateFormat('MMM').format(DateTime(2000, m));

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
    int? lowPercent,
  }) =>
      ExcelOptions(
        lowInRed: lowInRed ?? _opts.lowInRed,
        dailyTotals: dailyTotals ?? _opts.dailyTotals,
        clearerGrid: clearerGrid ?? _opts.clearerGrid,
        summarySheet: summarySheet ?? _opts.summarySheet,
        lowPercent: lowPercent ?? _opts.lowPercent,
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
