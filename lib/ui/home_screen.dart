import 'package:flutter/material.dart';

import '../app.dart';
import '../data/dates.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/backup.dart';
import 'archived_classes_screen.dart';
import 'attendance_screen.dart';
import 'backup_screen.dart';
import 'common.dart';
import 'export_screen.dart';
import 'students_screen.dart';
import 'theme.dart';
import 'update_prompt.dart';
import 'crafted_by.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // When the app is left open overnight, "today" must roll over on resume.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
        onResume: () => mounted ? setState(() {}) : null);
    // Quietly checks for an update when the app opens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final updates = AppScope.of(context).updates;
      if (updates != null) checkForUpdate(context, updates);
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _addClass(BuildContext context) async {
    final repo = AppScope.of(context).repo;
    final inUse = await repo.classNamesInUse();
    if (!context.mounted) return;
    final name = await askText(context,
        title: 'New class',
        label: 'Class name (e.g. 11-A Maths)',
        action: 'Add',
        validate: (t) => Repository.classNameProblem(t, inUse));
    if (name == null || !context.mounted) return;
    int? id;
    await guard(context, () async => id = await repo.addClass(name));
    if (id == null || !context.mounted) return;
    // A new class needs students before attendance can be taken.
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => StudentsScreen(classId: id!)));
  }

  @override
  Widget build(BuildContext context) {
    final backup = AppScope.of(context).backup;
    return Scaffold(
      // Maker's mark, pinned at the foot of every full screen.
      bottomNavigationBar: const CraftedBy(),
      appBar: AppBar(
        title: const Text('Upasthiti'),
        actions: [
          IconButton(
            tooltip: 'Export to Excel',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const ExportScreen())),
          ),
          ValueListenableBuilder<BackupStatus>(
            valueListenable: backup.status,
            builder: (context, s, _) => IconButton(
              tooltip: 'Backup',
              icon: Badge(
                isLabelVisible: !s.hasFolder || s.lastError != null,
                child: const Icon(Icons.settings_backup_restore),
              ),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const BackupScreen())),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              final updates = AppScope.of(context).updates;
              if (v == 'update' && updates != null) {
                checkForUpdate(context, updates, manual: true);
              }
              if (v == 'archived') {
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const ArchivedClassesScreen()));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'archived', child: Text('Archived classes')),
              PopupMenuItem(value: 'update', child: Text('Check for updates')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addClass(context),
        icon: const Icon(Icons.add),
        label: const Text('Add class'),
      ),
      body: RepoBuilder<(List<SchoolClass>, Map<int, DaySummary>)>(
        load: (repo) async =>
            (await repo.classes(), await repo.daySummaries(dayKey(today()))),
        builder: (context, data) {
          final (classes, summaries) = data;
          if (classes.isEmpty) {
            return EmptyState(
              icon: Icons.class_outlined,
              title: 'No classes yet',
              message: 'Tap "Add class" below to add your first class.',
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                child: Text('Today · ${longDay(today())}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              for (final c in classes) ...[
                _ClassCard(cls: c, summary: summaries[c.id]),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ClassCard extends StatelessWidget {
  const _ClassCard({required this.cls, required this.summary});

  final SchoolClass cls;
  final DaySummary? summary;

  Future<void> _menu(BuildContext context, String action) async {
    final repo = AppScope.of(context).repo;
    switch (action) {
      case 'students':
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => StudentsScreen(classId: cls.id)));
      case 'rename':
        final inUse = await repo.classNamesInUse(exceptId: cls.id);
        if (!context.mounted) return;
        final name = await askText(context,
            title: 'Rename class',
            label: 'Class name',
            initial: cls.name,
            validate: (t) => Repository.classNameProblem(t, inUse));
        if (name != null && context.mounted) {
          await guard(context, () => repo.renameClass(cls.id, name));
        }
      case 'archive':
        final ok = await confirm(context,
            title: 'Archive ${cls.name}?',
            message:
                'It moves to "Archived classes", where you can restore it. '
                'Its attendance is kept and can still be exported.',
            action: 'Archive');
        if (ok && context.mounted) {
          await guard(context, () => repo.setClassArchived(cls.id, true));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = summary ?? const DaySummary(total: 0, present: 0, absent: 0);
    final String status;
    final Color color;
    if (s.total == 0) {
      status = 'No students yet';
      color = t.colorScheme.outline;
    } else if (s.complete) {
      status = 'Done · ${s.present} present, ${s.absent} absent';
      color = presentColor;
    } else if (s.notStarted) {
      status = 'Not taken today · ${s.total} '
          'student${s.total == 1 ? '' : 's'}';
      color = t.colorScheme.onSurfaceVariant;
    } else {
      status = 'Incomplete · ${s.marked} of ${s.total} marked';
      color = Colors.amber;
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => s.total == 0
                ? StudentsScreen(classId: cls.id)
                : AttendanceScreen(classId: cls.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 4, 16),
          child: Row(
            children: [
              Icon(
                s.complete ? Icons.check_circle : Icons.circle_outlined,
                color: color,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(cls.name, style: t.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(status,
                        style: t.textTheme.bodySmall?.copyWith(color: color)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (v) => _menu(context, v),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'students', child: Text('Students')),
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'archive', child: Text('Archive')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
