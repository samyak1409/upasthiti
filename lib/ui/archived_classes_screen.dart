import 'package:flutter/material.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'common.dart';
import 'crafted_by.dart';

class ArchivedClassesScreen extends StatelessWidget {
  const ArchivedClassesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.of(context).repo;
    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
      appBar: AppBar(title: const Text('Archived classes')),
      body: RepoBuilder<List<SchoolClass>>(
        load: (repo) => repo.classes(archived: true),
        builder: (context, classes) {
          if (classes.isEmpty) {
            return const EmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'Nothing archived',
              message: 'Classes you archive (e.g. at the end of a session) '
                  'appear here. Their attendance can still be exported.',
            );
          }
          return ListView(
            children: [
              for (final c in classes)
                ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(c.name),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'restore') {
                        await _restore(context, repo, c);
                      } else if (v == 'delete') {
                        final ok = await confirm(context,
                            title: 'Delete ${c.name} forever?',
                            message: 'This deletes the class, its students and '
                                'ALL of its attendance. This cannot be undone. '
                                'Export it to Excel first if you may need it.',
                            action: 'Delete forever',
                            destructive: true);
                        if (ok && context.mounted) {
                          await guard(context, () => repo.deleteClass(c.id));
                        }
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'restore', child: Text('Restore')),
                      PopupMenuItem(
                          value: 'delete', child: Text('Delete forever')),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Restores [c]. If a current class has its name, asks for a new name first
/// (Restore stays disabled while the name is still taken).
Future<void> _restore(
    BuildContext context, Repository repo, SchoolClass c) async {
  final inUse = await repo.classNamesInUse(exceptId: c.id);
  if (!context.mounted) return;
  if (!inUse.contains(c.name.toLowerCase())) {
    await guard(context, () => repo.setClassArchived(c.id, false));
    return;
  }
  final name = await askText(context,
      title: 'Restore ${c.name}',
      label: 'Class name',
      initial: c.name,
      action: 'Restore',
      message: 'A current class is already named "${c.name}", so choose '
          'another name.',
      validate: (t) => Repository.classNameProblem(t, inUse));
  if (name == null || !context.mounted) return;
  await guard(
      context, () => repo.setClassArchived(c.id, false, newName: name));
}
