import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/app.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/services/backup.dart';

import 'backup_test.dart' show FakeFolder;
import 'helpers.dart';

void main() {
  testWidgets('home → mark all absent → tap one present → saved to DB',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    late int classId, s1, s2;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      classId = await repo.addClass('11-A Maths');
      s1 = await repo.addStudent(classId, 'Aarav', roll: 1);
      s2 = await repo.addStudent(classId, 'Bela', roll: 2);
      backup = BackupService(
          repo: repo,
          folder: FakeFolder(),
          localDir: Directory.systemTemp.createTempSync('upasthiti_w'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder();
    });

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await settle();
    expect(find.text('11-A Maths'), findsOneWidget);
    expect(find.textContaining('Not taken today'), findsOneWidget);

    await tester.tap(find.text('11-A Maths'));
    await settle();
    expect(find.text('Aarav'), findsOneWidget);

    await tester.tap(find.text('All absent'));
    await settle();
    await tester.tap(find.text('Bela'));
    await settle();

    final marks = await tester.runAsync(() => repo.marks(classId, dayKey(today())));
    expect(marks, {s1: false, s2: true});

    // Back on home, today's status reflects it.
    await tester.pageBack();
    await settle();
    expect(find.textContaining('Done · 1 present, 1 absent'), findsOneWidget);

    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('without a backup folder only the setup screen is shown',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    final folder = FakeFolder();
    await tester.runAsync(() async {
      repo = await openTestRepo();
      await repo.addClass('11-A Maths');
      backup = BackupService(
          repo: repo,
          folder: folder,
          localDir: Directory.systemTemp.createTempSync('upasthiti_s'),
          debounce: const Duration(hours: 1));
      await backup.init();
    });
    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await tester.pump();
    expect(find.text('Welcome to Upasthiti'), findsOneWidget);
    expect(find.text('11-A Maths'), findsNothing);

    await tester.tap(find.text('Choose backup folder'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('11-A Maths'), findsOneWidget);

    // Folder disappears later -> blocked again.
    folder.accessible = false;
    await tester.runAsync(backup.recheckFolder);
    await tester.pump();
    expect(find.text('Backup folder not available'), findsOneWidget);

    backup.dispose();
    await tester.runAsync(repo.close);
  });
}
