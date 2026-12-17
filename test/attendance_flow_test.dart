import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/app.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/services/backup.dart';
import 'package:upasthiti/ui/common.dart';
import 'package:upasthiti/ui/crafted_by.dart';
import 'package:upasthiti/ui/theme.dart';

import 'backup_test.dart' show FakeFolder;
import 'helpers.dart';

void main() {
  testWidgets('home → mark all absent → tap one present → saved to DB',
      (tester) async {
    // Pixel-sized screen (1080x2424 px at 2.625x = 411x923 logical).
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    late Repository repo;
    late BackupService backup;
    late int classId, s1, s2;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      classId = await repo.addClass('11th B - Mathematics');
      s1 = await repo.addStudent(classId, 'Aditi', roll: 1);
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
    expect(find.text('11th B - Mathematics'), findsOneWidget);
    expect(find.textContaining('Not taken today'), findsOneWidget);

    await tester.tap(find.text('11th B - Mathematics'));
    await settle();
    expect(find.text('Aditi'), findsOneWidget);

    await tester.tap(find.text('All absent'));
    await settle();
    await tester.tap(find.text('Bela'));
    await settle();

    final marks = await tester.runAsync(() => repo.marks(classId, dayKey(today())));
    expect(marks, {s1: false, s2: true});

    // All present over existing marks asks first; Cancel changes nothing.
    await tester.tap(find.text('All present'));
    await settle();
    expect(find.text('Mark everyone present?'), findsOneWidget);
    expect(find.text('1 student marked absent will become present.'),
        findsOneWidget);
    final confirmBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Mark all present'));
    expect(confirmBtn.style!.backgroundColor!.resolve({}), presentColor);
    await tester.tap(find.text('Cancel'));
    await settle();
    expect(await tester.runAsync(() => repo.marks(classId, dayKey(today()))),
        {s1: false, s2: true});

    // Confirming applies it.
    await tester.tap(find.text('All present'));
    await settle();
    await tester.tap(find.text('Mark all present'));
    await settle();
    expect(await tester.runAsync(() => repo.marks(classId, dayKey(today()))),
        {s1: true, s2: true});
    // Put back the state the rest of this test expects.
    await tester.tap(find.text('Aditi'));
    await settle();

    // Students screen (with the labelled "Paste list" action) lays out
    // without overflow on a phone-sized screen.
    await tester.tap(find.byTooltip('Students'));
    await settle();
    expect(tester.takeException(), isNull);
    // One "Add students" button: names only, numbered by the app in order.
    // A line starting with a number is an error and blocks Add.
    await tester.tap(find.text('Add students'));
    await settle();
    await tester.enterText(find.byType(TextField), 'Riya\n10 Kriti');
    await tester.pump();
    expect(find.text('Line 2 starts with a number. Type names only.'),
        findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Add 2'))
            .onPressed,
        isNull);
    await tester.enterText(find.byType(TextField), 'Riya\nKriti');
    await tester.pump();
    expect(find.text('Will get roll no. 3 to 4, in this order.'), findsOneWidget);
    await tester.tap(find.text('Add 2'));
    await settle();
    expect(find.text('Riya'), findsOneWidget);
    expect(find.text('Kriti'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);

    // Editing: a roll number already in use, or none, blocks Save.
    await tester.tap(find.text('Kriti'));
    await settle();
    final rollField = find.widgetWithText(TextField, 'Roll no.');
    await tester.enterText(rollField, '2');
    await tester.pump();
    expect(find.text('Roll 2 is taken by Bela.'), findsOneWidget);
    FilledButton save() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));
    expect(save().onPressed, isNull);
    await tester.enterText(rollField, '');
    await tester.pump();
    expect(find.text('Roll no. is required.'), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.enterText(rollField, '4');
    await tester.enterText(find.widgetWithText(TextField, 'Name'), '4 Kriti');
    await tester.pump();
    expect(find.text("A name can't start with a number."), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await settle();

    // Removing asks first; Cancel keeps the student.
    final removeRiya = find.descendant(
        of: find.widgetWithText(ListTile, 'Riya'),
        matching: find.byTooltip('Remove from class'));
    await tester.tap(removeRiya);
    await settle();
    expect(find.text('Remove Riya?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle();
    expect(find.text('Removed students (1)'), findsNothing);
    await tester.tap(removeRiya);
    await settle();
    await tester.tap(find.text('Remove'));
    await settle();
    expect(find.text('Removed students (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await settle();

    // Large system font (e.g. an older user's phone): still no overflow.
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await settle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Students'));
    await settle();
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await settle();
    expect(tester.takeException(), isNull);

    // Back on home, today's status reflects it.
    await tester.pageBack();
    await settle();
    expect(find.textContaining('Incomplete · 2 of 3 marked'), findsOneWidget);

    // A tap made right before going Back is still saved (H4): reopen the
    // class, tap twice quickly and leave without waiting.
    await tester.tap(find.text('11th B - Mathematics'));
    await settle();
    final before = await tester.runAsync(
        () => repo.marks(classId, dayKey(today())));
    await tester.tap(find.text('Aditi'));
    await tester.tap(find.text('Bela'));
    await tester.pageBack(); // no waiting
    await settle();
    final after = await tester.runAsync(
        () => repo.marks(classId, dayKey(today())));
    expect(after![s1], before![s1] == true ? false : true);
    expect(after[s2], before[s2] == true ? false : true);
    // Put the two marks back.
    await tester.tap(find.text('11th B - Mathematics'));
    await settle();
    await tester.tap(find.text('Aditi'));
    await tester.tap(find.text('Bela'));
    await settle();
    await tester.pageBack();
    await settle();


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

  testWidgets('first launch: backup found in chosen folder can be restored',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    final folder = FakeFolder();
    await tester.runAsync(() async {
      final other = await openTestRepo();
      final c = await other.addClass('12-B Maths');
      await other.addStudents(c, ['Aditi', 'Diya']);
      folder.files[backupFileName(DateTime(2026, 12, 1))] =
          await encodeBackup(other, now: DateTime(2026, 12, 1, 13, 5));
      await other.close();
      repo = await openTestRepo();
      backup = BackupService(
          repo: repo,
          folder: folder,
          localDir: Directory.systemTemp.createTempSync('upasthiti_r'),
          debounce: const Duration(hours: 1));
      await backup.init();
    });
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await tester.pump();
    await tester.tap(find.text('Choose backup folder'));
    await settle();
    expect(find.text('Restore backup?'), findsOneWidget);
    expect(
        find.text('This folder has a backup from 1 Dec 2026, 1:05 PM '
            '(1 class, 2 students).'),
        findsOneWidget);
    await tester.tap(find.text('Restore'));
    await settle();
    await settle(); // home loads its list after the restore
    expect(find.text('12-B Maths'), findsOneWidget);
    expect(tester.takeException(), isNull);

    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('screen left open overnight moves to the new today on resume',
      (tester) async {
    clockNow = () => DateTime(2026, 12, 16, 23, 50);
    addTearDown(() => clockNow = DateTime.now);
    late Repository repo;
    late BackupService backup;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      final c = await repo.addClass('11-A Maths');
      await repo.addStudents(c, ['Aditi']);
      backup = BackupService(
          repo: repo,
          folder: FakeFolder(),
          localDir: Directory.systemTemp.createTempSync('upasthiti_d'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder();
    });
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await settle();
    await tester.tap(find.text('11-A Maths'));
    await settle();
    expect(find.text('Today · Wed, 16 Dec 2026'), findsOneWidget);

    // Next morning, the app is brought back.
    clockNow = () => DateTime(2026, 12, 17, 8, 0);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle();
    expect(find.text('Today · Thu, 17 Dec 2026'), findsOneWidget);
    expect(find.textContaining('16 Dec'), findsNothing);

    await tester.pumpWidget(const SizedBox()); // dispose (cancels timers)
    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('download shows "Open", which opens the saved file',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    late Repository repo;
    late BackupService backup;
    final folder = FakeFolder();
    await tester.runAsync(() async {
      repo = await openTestRepo();
      final c = await repo.addClass('11-A Maths');
      await repo.addStudents(c, ['Aditi']);
      backup = BackupService(
          repo: repo,
          folder: folder,
          localDir: Directory.systemTemp.createTempSync('upasthiti_o'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder();
    });
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await settle();
    await tester.tap(find.byTooltip('Export to Excel'));
    await settle();
    expect(find.text('Excel options'), findsOneWidget);
    expect(find.text('All on'), findsOneWidget);
    await tester.tap(find.text('Download Excel'));
    await settle();
    // A "Saved" dialog with Close and Open (not a snack bar).
    expect(find.text('Saved'), findsOneWidget);
    expect(find.textContaining('Saved to Drive as\nAttendance 11-A Maths'),
        findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await settle();
    expect(folder.opened.single, startsWith('content://file/Attendance 11-A Maths'));
    expect(tester.takeException(), isNull);

    backup.dispose();
    await tester.runAsync(repo.close);
  });

  for (final systemFont in [1.0, 1.3, 2.0]) {
    testWidgets('every screen and dialog fits at phone font x$systemFont',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2424);
      tester.view.devicePixelRatio = 2.625;
      tester.platformDispatcher.textScaleFactorTestValue = systemFont;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      late Repository repo;
      late BackupService backup;
      await tester.runAsync(() async {
        repo = await openTestRepo();
        final c = await repo.addClass('11th B - Mathematics (Section 2)');
        await repo.addStudents(c, ['Aditi Sharma Kumar Verma', 'Diya']);
        final archived = await repo.addClass('Old class');
        await repo.setClassArchived(archived, true);
        backup = BackupService(
            repo: repo,
            folder: FakeFolder(),
            localDir: Directory.systemTemp.createTempSync('upasthiti_f'),
            debounce: const Duration(hours: 1));
        await backup.init();
        await backup.chooseFolder();
      });
      Future<void> settle() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      Future<void> visit(String what) async {
        await settle();
        final e = tester.takeException();
        expect(e, isNull, reason: '$what at phone font x$systemFont: $e');
      }

      Future<void> back() async {
        await tester.pageBack();
        await settle();
      }

      Future<void> closeDialog() async {
        await tester.tap(find.text('Cancel').last);
        await settle();
      }

      await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
      await visit('Home');

      await tester.tap(find.text('Class')); // + Class
      await visit('New class dialog');
      await closeDialog();

      await tester.tap(find.text('11th B - Mathematics (Section 2)'));
      await visit('Attendance');
      await tester.tap(find.text('Aditi Sharma Kumar Verma'));
      await tester.tap(find.text('All absent'));
      await visit('Mark all dialog');
      await closeDialog();

      await tester.tap(find.byTooltip('Students'));
      await visit('Students');
      await tester.tap(find.text('Add students'));
      await visit('Add students dialog');
      await closeDialog();
      await tester.tap(find.text('Diya'));
      await visit('Edit student dialog');
      await closeDialog();
      await back();
      await back();

      await tester.tap(find.byTooltip('Export to Excel'));
      await visit('Export');
      await tester.scrollUntilVisible(find.text('Excel options'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(find.text('Excel options'));
      await visit('Export options open');
      expect(find.text('Low attendance in red'), findsOneWidget);
      await back();

      await tester.tap(find.byTooltip('Backup'));
      await visit('Backup');
      await back();

      await tester.tap(find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(PopupMenuButton<String>)));
      await settle();
      await tester.tap(find.text('Archived classes'));
      await visit('Archived classes');
      await back();

      backup.dispose();
      await tester.runAsync(repo.close);
    });
  }

  testWidgets('a refused action is explained in a dialog; errors never stack',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    late int a;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      final c = await repo.addClass('11-A Maths');
      a = await repo.addStudent(c, 'Aditi', roll: 1);
      await repo.setStudentArchived(a, true);
      await repo.addStudent(c, 'Kriti', roll: 1); // takes roll 1
      backup = BackupService(
          repo: repo,
          folder: FakeFolder(),
          localDir: Directory.systemTemp.createTempSync('upasthiti_e'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder();
    });
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await settle();
    await tester.tap(find.text('11-A Maths'));
    await settle();
    await tester.tap(find.byTooltip('Students'));
    await settle();
    await tester.tap(find.text('Removed students (1)'));
    await settle();
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await settle();
    await tester.tap(find.text('Restore'));
    await settle();
    // Explained in a dialog that stays until OK.
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text("Roll 1 is now Kriti's. Change Kriti's roll first."),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(AlertDialog), findsOneWidget);

    // A second error while one is open is not stacked on top.
    final ctx = tester.element(find.byType(AlertDialog));
    showError(ctx, 'Another failure');
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Another failure'), findsNothing);

    await tester.tap(find.text('OK'));
    await settle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Removed students (1)'), findsOneWidget); // not restored

    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('seven taps on the mark load sample data into an empty app only',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      backup = BackupService(
          repo: repo,
          folder: FakeFolder(),
          localDir: Directory.systemTemp.createTempSync('upasthiti_s7'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder();
    });
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> sevenTaps() async {
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.byType(CraftedBy));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await settle();
    expect(find.text('No classes yet'), findsOneWidget);
    expect(find.textContaining('CRAFTED WITH', findRichText: true),
        findsOneWidget);

    await sevenTaps();
    await settle();
    expect(find.text(kSampleDataMessage), findsOneWidget); // the toast
    expect(find.text('11-A Maths'), findsOneWidget);
    expect(find.text('12-B Maths'), findsOneWidget);
    final seeded = await tester.runAsync(repo.dump);

    // Data is there now: seven more taps do nothing at all.
    await tester.pump(const Duration(seconds: 6)); // toast gone
    await sevenTaps();
    await settle();
    expect(find.text(kSampleDataMessage), findsNothing);
    expect(await tester.runAsync(repo.dump), seeded);

    await tester.pumpWidget(const SizedBox());
    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('a lone tap on SAMYAK opens the site after 1 s; more do not',
      (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        bottomNavigationBar: CraftedBy(openSite: () async => opened++),
      ),
    ));
    await tester.tapOnText(find.textRange.ofSubstring('SAMYAK'));
    await tester.pump(const Duration(milliseconds: 900));
    expect(opened, 0, reason: 'waits one run window');
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, 1);

    // Two quick taps: someone going for the seven, not the link.
    await tester.pump(const Duration(seconds: 2));
    await tester.tapOnText(find.textRange.ofSubstring('SAMYAK'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapOnText(find.textRange.ofSubstring('SAMYAK'));
    await tester.pump(const Duration(seconds: 3));
    expect(opened, 1);
  });

  testWidgets('seven taps do nothing before a backup folder is chosen',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    await tester.runAsync(() async {
      repo = await openTestRepo();
      backup = BackupService(
          repo: repo,
          folder: FakeFolder(),
          localDir: Directory.systemTemp.createTempSync('upasthiti_s0'),
          debounce: const Duration(hours: 1));
      await backup.init();
    });
    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await tester.pump();
    expect(find.text('Welcome to Upasthiti'), findsOneWidget);
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byType(CraftedBy));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.text(kSampleDataMessage), findsNothing);
    expect(await tester.runAsync(repo.hasAnyData), isFalse);
    await tester.pumpWidget(const SizedBox());
    backup.dispose();
    await tester.runAsync(repo.close);
  });

  testWidgets('seven taps do nothing if the folder already has a backup',
      (tester) async {
    late Repository repo;
    late BackupService backup;
    final folder = FakeFolder();
    await tester.runAsync(() async {
      final other = await openTestRepo();
      await other.addClass('Real class');
      folder.files[backupFileName(DateTime(2026, 12, 1))] =
          await encodeBackup(other);
      await other.close();
      repo = await openTestRepo();
      backup = BackupService(
          repo: repo,
          folder: folder,
          localDir: Directory.systemTemp.createTempSync('upasthiti_sb'),
          debounce: const Duration(hours: 1));
      await backup.init();
      await backup.chooseFolder(); // restore declined (no prompt handler)
    });
    await tester.pumpWidget(UpasthitiApp(repo: repo, backup: backup));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byType(CraftedBy));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.text(kSampleDataMessage), findsNothing);
    expect(await tester.runAsync(repo.hasAnyData), isFalse);
    await tester.pumpWidget(const SizedBox());
    backup.dispose();
    await tester.runAsync(repo.close);
  });
}
