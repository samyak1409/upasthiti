import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/student_list_parser.dart';
import 'common.dart';

/// Add, edit, archive (remove) and restore students of one class.
class StudentsScreen extends StatelessWidget {
  const StudentsScreen({super.key, required this.classId});

  final int classId;

  Future<void> _add(BuildContext context) async {
    final repo = AppScope.of(context).repo;
    final next = await repo.maxRoll(classId) + 1;
    if (!context.mounted) return;
    final r = await _editStudent(context, title: 'Add student', roll: next);
    if (r == null || !context.mounted) return;
    await guard(context, () => repo.addStudent(classId, r.name, roll: r.roll));
  }

  Future<void> _paste(BuildContext context) async {
    final repo = AppScope.of(context).repo;
    final max = await repo.maxRoll(classId);
    if (!context.mounted) return;
    final list = await showDialog<List<({String name, int? roll})>>(
      context: context,
      builder: (_) => _PasteDialog(currentMaxRoll: max),
    );
    if (list == null || list.isEmpty || !context.mounted) return;
    await guard(context, () => repo.addStudents(classId, list));
    if (context.mounted) {
      showMessage(context,
          'Added ${list.length} student${list.length == 1 ? '' : 's'}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.of(context).repo;
    return Scaffold(
      appBar: AppBar(
        title: RepoBuilder<SchoolClass?>(
          load: (repo) => repo.classById(classId),
          builder: (_, c) => Text('Students · ${c?.name ?? ''}'),
        ),
        actions: [
          IconButton(
            tooltip: 'Paste a list',
            icon: const Icon(Icons.playlist_add),
            onPressed: () => _paste(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Student'),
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
              message: 'Add students one by one, or paste a whole list '
                  '(one name per line, e.g. copied from WhatsApp or Excel).',
              action: Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => _add(context),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Add student'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _paste(context),
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Paste list'),
                  ),
                ],
              ),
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
                    final r = await _editStudent(context,
                        title: 'Edit student', name: s.name, roll: s.roll);
                    if (r != null && context.mounted) {
                      await guard(context,
                          () => repo.updateStudent(s.id, name: r.name, roll: r.roll));
                    }
                  },
                  trailing: IconButton(
                    tooltip: 'Remove from class',
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: () async {
                      await guard(context,
                          () => repo.setStudentArchived(s.id, true));
                      if (!context.mounted) return;
                      showMessage(
                        context,
                        '${s.name} removed. Past attendance is kept.',
                        action: SnackBarAction(
                          label: 'Undo',
                          onPressed: () => repo.setStudentArchived(s.id, false),
                        ),
                      );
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
                              await guard(context,
                                  () => repo.setStudentArchived(s.id, false));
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
  final int? roll;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SizedBox(
      width: 36,
      child: Text(roll?.toString() ?? '–',
          textAlign: TextAlign.center,
          style: t.textTheme.titleSmall
              ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
    );
  }
}

Future<({String name, int? roll})?> _editStudent(
  BuildContext context, {
  required String title,
  String name = '',
  int? roll,
}) {
  return showDialog(
    context: context,
    builder: (_) => _StudentDialog(title: title, name: name, roll: roll),
  );
}

class _StudentDialog extends StatefulWidget {
  const _StudentDialog({required this.title, required this.name, this.roll});

  final String title;
  final String name;
  final int? roll;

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

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, (name: name, roll: int.tryParse(_roll.text.trim())));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _roll,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: const InputDecoration(labelText: 'Roll no. (optional)'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ListenableBuilder(
          listenable: _name,
          builder: (context, _) => FilledButton(
            onPressed: _name.text.trim().isEmpty ? null : _submit,
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.currentMaxRoll});
  final int currentMaxRoll;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste student list'),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: _c,
          autofocus: true,
          minLines: 8,
          maxLines: 12,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'One student per line, e.g.\n1 Aarav Sharma\n2 Diya Patel\n'
                'Roll numbers are optional.',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ListenableBuilder(
          listenable: _c,
          builder: (context, _) {
            final list = parseStudentList(_c.text,
                currentMaxRoll: widget.currentMaxRoll);
            return FilledButton(
              onPressed: list.isEmpty ? null : () => Navigator.pop(context, list),
              child: Text(list.isEmpty ? 'Add' : 'Add ${list.length}'),
            );
          },
        ),
      ],
    );
  }
}
