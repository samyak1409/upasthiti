import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/roll_rules.dart';
import '../data/student_list_parser.dart';
import 'common.dart';
import 'crafted_by.dart';

/// Add, edit, archive (remove) and restore students of one class.
class StudentsScreen extends StatelessWidget {
  const StudentsScreen({super.key, required this.classId});

  final int classId;

  /// One flow for adding one or many students: a single box, one name per
  /// line, in roll order. The app assigns the roll numbers.
  Future<void> _add(BuildContext context) async {
    final repo = AppScope.of(context).repo;
    final max = await repo.maxRoll(classId);
    if (!context.mounted) return;
    final list = await showDialog<List<String>>(
      context: context,
      builder: (_) => _AddStudentsDialog(currentMaxRoll: max),
    );
    if (list == null || list.isEmpty || !context.mounted) return;
    var saved = false;
    await guard(context, () async {
      await repo.addStudents(classId, list);
      saved = true;
    });
    if (saved && context.mounted) {
      showMessage(
          context,
          list.length == 1
              ? 'Added ${list.single}'
              : 'Added ${list.length} students');
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.of(context).repo;
    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
      appBar: AppBar(
        title: RepoBuilder<SchoolClass?>(
          load: (repo) => repo.classById(classId),
          builder: (_, c) => Text('Students · ${c?.name ?? ''}'),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Add students'),
      ),
      body: RepoBuilder<(List<Student>, List<Student>)>(
        load: (repo) async => (
          await repo.students(classId),
          await repo.students(classId, archived: true),
        ),
        builder: (context, data) {
          final (active, archived) = data;
          if (active.isEmpty && archived.isEmpty) {
            return EmptyState(
              icon: Icons.people_outline,
              title: 'No students yet',
              message: 'Tap "Add students" below. Add one name, or paste a '
                  'whole list (one name per line, e.g. copied from WhatsApp or '
                  'Excel).',
            );
          }
          final t = Theme.of(context);
          return ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                    '${active.length} student${active.length == 1 ? '' : 's'}',
                    style: t.textTheme.titleSmall
                        ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
              for (final s in active)
                ListTile(
                  leading: _RollText(s.roll),
                  title: Text(s.name),
                  onTap: () async {
                    final taken =
                        await repo.rollsInUse(classId, exceptId: s.id);
                    if (!context.mounted) return;
                    final r = await _editStudent(context,
                        title: 'Edit student',
                        name: s.name,
                        roll: s.roll,
                        taken: taken);
                    if (r != null && context.mounted) {
                      await guard(context,
                          () => repo.updateStudent(s.id, name: r.name, roll: r.roll));
                    }
                  },
                  trailing: IconButton(
                    tooltip: 'Remove from class',
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: () async {
                      final ok = await confirm(context,
                          title: 'Remove ${s.name}?',
                          message: 'Their past attendance is kept. You can '
                              'restore them from "Removed students".',
                          action: 'Remove');
                      if (ok && context.mounted) {
                        await guard(context,
                            () => repo.setStudentArchived(s.id, true));
                      }
                    },
                  ),
                ),
              if (archived.isNotEmpty)
                ExpansionTile(
                  title: Text('Removed students (${archived.length})'),
                  subtitle: const Text('Their past attendance is kept'),
                  children: [
                    for (final s in archived)
                      ListTile(
                        leading: _RollText(s.roll),
                        title: Text(s.name),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'restore') {
                              await _restoreStudent(context, s);
                            } else if (v == 'delete') {
                              final ok = await confirm(context,
                                  title: 'Delete ${s.name} forever?',
                                  message:
                                      'This also deletes all of their past '
                                      'attendance. This cannot be undone.',
                                  action: 'Delete forever',
                                  destructive: true);
                              if (ok && context.mounted) {
                                await guard(
                                    context, () => repo.deleteStudent(s.id));
                              }
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'restore', child: Text('Restore')),
                            PopupMenuItem(
                                value: 'delete', child: Text('Delete forever')),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RollText extends StatelessWidget {
  const _RollText(this.roll);
  final int roll;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SizedBox(
      width: 36,
      child: Text('$roll',
          textAlign: TextAlign.center,
          style: t.textTheme.titleSmall
              ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
    );
  }
}

Future<({String name, int roll})?> _editStudent(
  BuildContext context, {
  required String title,
  String name = '',
  int? roll,
  required Map<int, String> taken,
  String action = 'Save',
  bool nameEditable = true,
  String? note,
}) {
  return showDialog(
    context: context,
    builder: (_) =>
        _StudentDialog(
            title: title,
            name: name,
            roll: roll,
            taken: taken,
            action: action,
            nameEditable: nameEditable,
            note: note),
  );
}

class _StudentDialog extends StatefulWidget {
  const _StudentDialog({
    required this.title,
    required this.name,
    this.roll,
    required this.taken,
    this.action = 'Save',
    this.nameEditable = true,
    this.note,
  });

  final String title;
  final String action;

  /// False when only the roll number may change (restoring a student).
  final bool nameEditable;

  /// Shown above the fields (e.g. why the roll number was changed).
  final String? note;
  final String name;
  final int? roll;

  /// Roll numbers used by the class's other current students.
  final Map<int, String> taken;

  @override
  State<_StudentDialog> createState() => _StudentDialogState();
}

class _StudentDialogState extends State<_StudentDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _roll = TextEditingController(text: widget.roll?.toString() ?? '');

  @override
  void dispose() {
    _name.dispose();
    _roll.dispose();
    super.dispose();
  }

  int? get _rollValue => int.tryParse(_roll.text.trim());

  String? get _rollError => rollProblem(_rollValue, widget.taken);

  /// Only real mistakes are shown; an empty name just keeps Save disabled.
  String? get _nameError =>
      _name.text.trim().isEmpty ? null : nameProblem(_name.text);

  bool get _canSave =>
      _name.text.trim().isNotEmpty && _nameError == null && _rollError == null;

  void _submit() {
    final name = _name.text.trim();
    if (!_canSave) return;
    Navigator.pop(context, (name: name, roll: _rollValue!));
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
          if (widget.note != null) ...[
            Text(widget.note!),
            const SizedBox(height: 8),
          ],
          ListenableBuilder(
            listenable: _roll,
            builder: (context, _) => TextField(
              controller: _roll,
              autofocus: !widget.nameEditable,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3), // 1–999
              ],
              decoration: InputDecoration(
                labelText: 'Roll no.',
                errorText: _rollError,
                errorMaxLines: 3,
              ),
            ),
          ),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _name,
            builder: (context, _) => TextField(
              controller: _name,
              enabled: widget.nameEditable,
              autofocus: widget.nameEditable,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Name',
                errorText: _nameError,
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
          listenable: Listenable.merge([_name, _roll]),
          builder: (context, _) => FilledButton(
            onPressed: _canSave ? _submit : null,
            child: Text(widget.action),
          ),
        ),
      ],
    );
  }
}

class _AddStudentsDialog extends StatefulWidget {
  const _AddStudentsDialog({required this.currentMaxRoll});

  /// Highest roll number used in the class so far; new ones follow it.
  final int currentMaxRoll;

  @override
  State<_AddStudentsDialog> createState() => _AddStudentsDialogState();
}

class _AddStudentsDialogState extends State<_AddStudentsDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final names = parseStudentNames(_c.text);
        final first = widget.currentMaxRoll + 1;
        final last = widget.currentMaxRoll + names.length;
        final problems = [
          ...nameProblems(names),
          if (names.isNotEmpty && last > maxRollNumber)
            'Roll numbers would go past $maxRollNumber.',
        ];
        final String? error = problems.isEmpty
            ? null
            : problems.length <= 3
                ? problems.join('\n')
                : '${problems.take(3).join('\n')}\n…and ${problems.length - 3} more.';
        final String helper = names.isEmpty
            ? 'Roll numbers start at $first, in the order typed.'
            : names.length == 1
                ? 'Will get roll no. $first.'
                : 'Will get roll no. $first to $last, in this order.';
        return AlertDialog(
          title: const Text('Add students'),
          content: SizedBox(
            width: double.maxFinite,
            child: TextField(
              controller: _c,
              autofocus: true,
              minLines: 6,
              maxLines: 12,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                hintText: 'One name per line, e.g.\nAditi Sharma\nDiya Patel',
                helperText: helper,
                helperMaxLines: 2,
                errorText: error,
                errorMaxLines: 4,
                alignLabelWithHint: true,
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: names.isEmpty || error != null
                  ? null
                  : () => Navigator.pop(context, names),
              child: Text(names.isEmpty ? 'Add' : 'Add ${names.length}'),
            ),
          ],
        );
      },
    );
  }
}

/// Restores [s]. If their roll number has meanwhile been given to someone
/// else, asks for a new one first (the next free roll is filled in).
Future<void> _restoreStudent(BuildContext context, Student s) async {
  final repo = AppScope.of(context).repo;
  final taken = await repo.rollsInUse(s.classId, exceptId: s.id);
  if (!context.mounted) return;
  if (rollProblem(s.roll, taken) == null) {
    await guard(context, () => repo.setStudentArchived(s.id, false));
    return;
  }
  final r = await _editStudent(context,
      title: 'Restore ${s.name}',
      name: s.name,
      roll: nextFreeRoll(taken),
      taken: taken,
      action: 'Restore',
      nameEditable: false,
      note: 'Roll ${s.roll} is now ${taken[s.roll]}\'s, so a free roll '
          'number is filled in. You can change it.');
  if (r == null || !context.mounted) return;
  await guard(
      context, () => repo.setStudentArchived(s.id, false, newRoll: r.roll));
}
