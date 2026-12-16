import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/dates.dart';
import '../data/models.dart';
import '../data/repository.dart';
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_classes == null) _loadClasses(AppScope.of(context).repo);
  }

  Future<void> _loadClasses(Repository repo) async {
    final active = await repo.classes();
    final archived = await repo.classes(archived: true);
    if (!mounted) return;
    setState(() {
      _classes = [...active, ...archived];
      _selected.addAll(active.map((c) => c.id));
    });
  }

  Future<void> _pickRange() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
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

  Future<void> _export() async {
    final repo = AppScope.of(context).repo;
    final classes = _classes!.where((c) => _selected.contains(c.id)).toList();
    if (classes.isEmpty) return;
    setState(() => _busy = true);
    try {
      final from = dayKey(_range.start), to = dayKey(_range.end);
      final reports = [
        for (final c in classes) await repo.report(c.id, from, to),
      ];
      final bytes = buildWorkbook(reports, _range.start, _range.end);
      final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final file = File('${dir.path}/${exportFileName(_range.start, _range.end)}');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [
          XFile(file.path,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
        ],
        subject: 'Attendance ${mediumDay(_range.start)} to ${mediumDay(_range.end)}',
      ));
    } catch (e) {
      if (mounted) showMessage(context, 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
                        '${_range.end.difference(_range.start).inDays + 1} days · tap to change'),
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
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy || _selected.isEmpty ? null : _export,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.ios_share),
                  label: const Text('Export & share'),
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
