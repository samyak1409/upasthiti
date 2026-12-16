import 'package:flutter/material.dart';

import '../app.dart';
import '../data/dates.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'common.dart';
import 'students_screen.dart';
import 'theme.dart';

/// Marks attendance for one class on one day.
///
/// Every tap is written to the database immediately; there is no Save
/// button and nothing can be lost by leaving the screen or closing the app.
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key, required this.classId, this.date});

  final int classId;

  /// Defaults to today.
  final DateTime? date;

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  late DateTime _date = dateOnly(widget.date ?? today());
  String _className = '';
  List<Student> _students = const [];
  Map<int, bool> _marks = {};
  bool _loading = true;
  int _loadGen = 0;

  /// Writes are chained so they reach the database in tap order.
  Future<void> _writes = Future.value();

  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _loadGen == 0) _load();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final key = dayKey(_date);
    Future<void> pending;
    SchoolClass? cls;
    List<Student> students;
    Map<int, bool> marks;
    // Never read while our own writes are queued, and if the user tapped
    // during the read, read again so a stale result can't hide that tap.
    do {
      pending = _writes;
      await pending;
      cls = await _repo.classById(widget.classId);
      students = await _repo.studentsForDay(widget.classId, key);
      marks = await _repo.marks(widget.classId, key);
    } while (!identical(pending, _writes));
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _className = cls?.name ?? '';
      _students = students;
      _marks = marks;
      _loading = false;
    });
  }

  void _write(Future<void> Function() op) {
    _writes = _writes.then((_) => op()).catchError((Object e) {
      if (!mounted) return;
      showMessage(context, 'Could not save: $e');
      _load(); // show what is really stored
    });
  }

  /// A bulk action's Undo would also revert taps made after it, so any
  /// individual change dismisses that Undo offer.
  void _dropUndo() => ScaffoldMessenger.of(context).hideCurrentSnackBar();

  void _toggle(Student s) {
    _dropUndo();
    // Unmarked -> Present -> Absent -> Present ...
    final next = _marks[s.id] == true ? false : true;
    setState(() => _marks[s.id] = next);
    final key = dayKey(_date);
    _write(() => _repo.setMark(s.id, key, next));
  }

  void _clear(Student s) {
    if (!_marks.containsKey(s.id)) return;
    _dropUndo();
    setState(() => _marks.remove(s.id));
    final key = dayKey(_date);
    _write(() => _repo.setMark(s.id, key, null));
  }

  void _setAll(bool present) {
    if (_students.isEmpty) return;
    final key = dayKey(_date);
    final before = {for (final s in _students) s.id: _marks[s.id]};
    if (before.values.every((v) => v == present)) return; // nothing changes
    final after = {for (final s in _students) s.id: present};
    setState(() => _marks = Map.of(after));
    _write(() => _repo.setMarks(key, after));
    // Undo is only worth offering if some marks would be lost.
    if (before.values.every((v) => v == null)) {
      _dropUndo();
      return;
    }
    showMessage(
      context,
      present ? 'Everyone marked present' : 'Everyone marked absent',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          if (!mounted || dayKey(_date) != key) return;
          setState(() {
            _marks = {
              for (final e in before.entries)
                if (e.value != null) e.key: e.value!,
            };
          });
          _write(() => _repo.setMarks(key, before));
        },
      ),
    );
  }

  void _goTo(DateTime d) {
    final day = dateOnly(d);
    if (day.isAfter(today())) return;
    _dropUndo();
    setState(() {
      _date = day;
      _loading = true;
    });
    _load();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: today(),
    );
    if (picked != null) _goTo(picked);
  }

  Future<void> _openStudents() async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => StudentsScreen(classId: widget.classId)));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final isToday = isSameDay(_date, today());
    final present = _marks.values.where((v) => v).length;
    final absent = _marks.values.where((v) => !v).length;
    final unmarked = _students.where((s) => !_marks.containsKey(s.id)).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(_className),
        actions: [
          IconButton(
            tooltip: 'Students',
            icon: const Icon(Icons.people_outline),
            onPressed: _openStudents,
          ),
        ],
      ),
      body: Column(
        children: [
          // Date bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous day',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () =>
                      _goTo(_date.subtract(const Duration(days: 1))),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      isToday ? 'Today · ${longDay(_date)}' : longDay(_date),
                      style: t.textTheme.titleSmall,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: isToday
                      ? null
                      : () => _goTo(_date.add(const Duration(days: 1))),
                ),
              ],
            ),
          ),
          // Bulk buttons + counts
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      foregroundColor: presentColor,
                      backgroundColor: presentColor.withValues(alpha: 0.14),
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: _students.isEmpty ? null : () => _setAll(true),
                    icon: const Icon(Icons.done_all),
                    label: const Text('All present'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      foregroundColor: absentColor,
                      backgroundColor: absentColor.withValues(alpha: 0.14),
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: _students.isEmpty ? null : () => _setAll(false),
                    icon: const Icon(Icons.remove_done),
                    label: const Text('All absent'),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                _Count(label: 'Present', value: present, color: presentColor),
                const SizedBox(width: 16),
                _Count(label: 'Absent', value: absent, color: absentColor),
                const SizedBox(width: 16),
                _Count(
                  label: 'Not marked',
                  value: unmarked,
                  color: unmarked == 0
                      ? t.colorScheme.outline
                      : Colors.amber,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _list(t)),
        ],
      ),
    );
  }

  Widget _list(ThemeData t) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_students.isEmpty) {
      return EmptyState(
        icon: Icons.people_outline,
        title: 'No students',
        message: 'Add students to this class to take attendance.',
        action: FilledButton.icon(
          onPressed: _openStudents,
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Add students'),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: _students.length,
      itemBuilder: (context, i) {
        final s = _students[i];
        final mark = _marks[s.id];
        return ListTile(
          key: ValueKey(s.id),
          minTileHeight: 60,
          onTap: () => _toggle(s),
          onLongPress: () => _clear(s),
          leading: SizedBox(
            width: 36,
            child: Text(
              s.roll?.toString() ?? '–',
              textAlign: TextAlign.center,
              style: t.textTheme.titleSmall
                  ?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
          title: Text(s.name),
          subtitle: s.archived ? const Text('Left the class') : null,
          trailing: _MarkPill(mark: mark),
        );
      },
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, required this.color});

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: '$value ',
            style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        TextSpan(
            text: label,
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}

class _MarkPill extends StatelessWidget {
  const _MarkPill({required this.mark});

  final bool? mark;

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outlineVariant;
    final (text, color) = switch (mark) {
      true => ('P', presentColor),
      false => ('A', absentColor),
      null => ('', outline),
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 44,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: mark == null ? null : color.withValues(alpha: 0.18),
        border: Border.all(color: color, width: 1.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text,
          style: TextStyle(
              color: color, fontWeight: FontWeight.w800, fontSize: 16)),
    );
  }
}
