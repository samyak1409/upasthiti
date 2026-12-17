import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../data/dates.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'common.dart';
import 'students_screen.dart';
import 'theme.dart';
import 'crafted_by.dart';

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

  /// Taken once, so queued saves never depend on this screen still being
  /// open: a tap made just before going Back is still written.
  late final Repository _repo;

  /// The calendar day the screen last saw as "today". Set in [initState]
  /// (not lazily, which would only read the clock at the first check).
  late DateTime _seenToday;
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _repo = AppScope.of(context).repo;
    _seenToday = today();
    // If the date changes while this screen is open (e.g. left open
    // overnight), a screen that was showing "today" moves to the new today,
    // so the next morning's taps never go to yesterday.
    // On resume the midnight timer is also re-aimed: Android pauses timers
    // while the phone sleeps, so after a night asleep it could fire late.
    _lifecycle = AppLifecycleListener(onResume: () {
      _checkDayChange();
      if (mounted) _scheduleMidnight();
    });
    _scheduleMidnight();
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _midnight?.cancel();
    super.dispose();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    _midnight = Timer(untilNextDay(), () {
      _checkDayChange();
      _scheduleMidnight();
    });
  }

  void _checkDayChange() {
    if (!mounted) return;
    final now = today();
    if (isSameDay(now, _seenToday)) return;
    final wasToday = isSameDay(_date, _seenToday);
    _seenToday = now;
    if (wasToday) {
      _goTo(now);
    } else {
      setState(() {}); // refresh the "Today" label and the next-day button
    }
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
      showError(context, errorText(e), title: 'Could not save');
      _load(); // show what is really stored
    });
  }

  void _toggle(Student s) {
    // Unmarked -> Present -> Absent -> Present ...
    final next = _marks[s.id] == true ? false : true;
    setState(() => _marks[s.id] = next);
    final key = dayKey(_date);
    _write(() => _repo.setMark(s.id, key, next));
  }

  void _clear(Student s) {
    if (!_marks.containsKey(s.id)) return;
    setState(() => _marks.remove(s.id));
    final key = dayKey(_date);
    _write(() => _repo.setMark(s.id, key, null));
  }

  /// Marks every listed student present or absent. If that would change
  /// marks already made, a confirmation dialog comes first, so nothing is
  /// ever overwritten by a stray tap.
  Future<void> _setAll(bool present) async {
    if (_students.isEmpty) return;
    final key = dayKey(_date);
    final current = [for (final s in _students) _marks[s.id]];
    if (current.every((v) => v == present)) return; // nothing would change
    final overwritten = current.where((v) => v != null && v != present).length;
    if (overwritten > 0) {
      final was = present ? 'absent' : 'present';
      final now = present ? 'present' : 'absent';
      final ok = await confirm(
        context,
        title: 'Mark everyone $now?',
        message: overwritten == 1
            ? '1 student marked $was will become $now.'
            : '$overwritten students marked $was will become $now.',
        action: 'Mark all $now',
        // Same colour as the button that was tapped: green / red.
        actionColor: present ? presentColor : absentColor,
      );
      if (!ok || !mounted || dayKey(_date) != key) return;
    }
    final after = {for (final s in _students) s.id: present};
    setState(() => _marks = Map.of(after));
    _write(() => _repo.setMarks(key, after));
  }

  /// Removes every mark for this day, after asking: unlike the other two
  /// bulk buttons, this can wipe a whole day's attendance.
  Future<void> _clearAll() async {
    if (_marks.isEmpty) return;
    final key = dayKey(_date);
    final p = _marks.values.where((v) => v).length;
    final a = _marks.length - p;
    final parts = [
      if (p > 0) '$p present',
      if (a > 0) '$a absent',
    ].join(' and ');
    final ok = await confirm(
      context,
      title: 'Clear all marks?',
      message: '$parts ${_marks.length == 1 ? 'mark' : 'marks'} for this day '
          '${_marks.length == 1 ? 'will be' : 'will all be'} removed.',
      action: 'Clear all',
      destructive: true,
    );
    if (!ok || !mounted || dayKey(_date) != key) return;
    final cleared = {for (final id in _marks.keys) id: null};
    // Removed students were shown only because they had a mark on this day,
    // so they go too, at once (as on reopening the day): "All present" can
    // never mark them again. The reload then confirms what is stored.
    setState(() {
      _marks = {};
      _students = _students.where((s) => !s.archived).toList();
    });
    _write(() => _repo.setMarks(key, cleared));
    _load();
  }

  void _goTo(DateTime d) {
    final day = dateOnly(d);
    if (day.isAfter(today()) || day.isBefore(firstDay)) return;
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
      firstDate: firstDay,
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
    // Also true with no students, which disables both buttons.
    final allPresent = _students.every((s) => _marks[s.id] == true);
    final allAbsent = _students.every((s) => _marks[s.id] == false);

    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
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
                  onPressed: isSameDay(_date, firstDay)
                      ? null
                      : () => _goTo(addDays(_date, -1)),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: _pickDate,
                    // Shrinks instead of overflowing on narrow screens or
                    // with a large system font.
                    child: _FitRow(
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      text: Text(
                        isToday ? 'Today · ${longDay(_date)}' : longDay(_date),
                        style: t.textTheme.titleSmall,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: isToday
                      ? null
                      : () => _goTo(addDays(_date, 1)),
                ),
              ],
            ),
          ),
          // Bulk buttons + counts
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: _SameSize(
              labels: const ['All present', 'All absent', 'Clear'],
              builder: (fit) => Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        foregroundColor: presentColor,
                        backgroundColor: presentColor.withValues(alpha: 0.14),
                        // Dimmed: only the text and icon fade, as on Clear.
                        disabledForegroundColor: presentColor.withValues(alpha: 0.38),
                        disabledBackgroundColor: presentColor.withValues(alpha: 0.14),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      // Dimmed when everyone is already present (it would do
                      // nothing), and while a day is loading (the list would
                      // still be the previous day's).
                      onPressed: _loading || allPresent
                          ? null
                          : () => _setAll(true),
                      child: fit(const Icon(Icons.done_all), 'All present'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        foregroundColor: absentColor,
                        backgroundColor: absentColor.withValues(alpha: 0.14),
                        // Dimmed: only the text and icon fade, as on Clear.
                        disabledForegroundColor: absentColor.withValues(alpha: 0.38),
                        disabledBackgroundColor: absentColor.withValues(alpha: 0.14),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _loading || allAbsent
                          ? null
                          : () => _setAll(false),
                      child: fit(const Icon(Icons.remove_done), 'All absent'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        foregroundColor: t.colorScheme.onSurfaceVariant,
                        backgroundColor: t.colorScheme.surfaceContainerHighest,
                        disabledForegroundColor:
                            t.colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
                        disabledBackgroundColor:
                            t.colorScheme.surfaceContainerHighest,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed:
                          _loading || _marks.isEmpty ? null : _clearAll,
                      child: fit(const Icon(Icons.clear_all), 'Clear'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _Count(label: 'Present', value: present, color: presentColor),
                _Count(label: 'Absent', value: absent, color: absentColor),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Tap a student: present / absent · Hold: clear',
                style: t.textTheme.bodySmall
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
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
        title: 'No students yet',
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
              '${s.roll}',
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

/// Gives several button labels (icon + text) the same scale: each is laid
/// out at the width of the widest one and shrunk to fit, so a short label
/// like "Clear" is never drawn bigger than "All present" beside it.
class _SameSize extends StatelessWidget {
  const _SameSize({required this.labels, required this.builder});

  final List<String> labels;
  final Widget Function(Widget Function(Widget icon, String text) fit) builder;

  static const _iconSize = 18.0, _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);
    var widest = 0.0;
    for (final l in labels) {
      final tp = TextPainter(
        text: TextSpan(text: l, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      if (tp.width > widest) widest = tp.width;
      tp.dispose();
    }
    final width = _iconSize + _gap + widest + 1; // +1: rounding slack
    return builder((icon, text) => FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: width,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                const SizedBox(width: _gap),
                Text(text, maxLines: 1, softWrap: false),
              ],
            ),
          ),
        ));
  }
}

/// Icon + text on one line that scales down to fit instead of overflowing.
class _FitRow extends StatelessWidget {
  const _FitRow({required this.icon, required this.text});

  final Widget icon;
  final Widget text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [icon, const SizedBox(width: 8), text],
      ),
    );
  }
}
