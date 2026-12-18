import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/services/backup.dart';

import 'helpers.dart';

class FakeFolder implements BackupFolder {
  final Map<String, Uint8List> files = {};
  int writes = 0;
  Uint8List? fileToPick;
  bool failWrites = false;
  bool accessible = true;
  bool cancelSaveAs = false;
  final Map<String, Uint8List> savedAs = {};
  String? lastInitialUri;

  @override
  Future<String?> pickFolder() async => 'content://tree/x';
  @override
  Future<String?> folderName(String uri) async => accessible ? 'Drive' : null;
  @override
  Future<String?> saveAs(String name, String mimeType, Uint8List bytes,
      {String? initialFolderUri}) async {
    lastInitialUri = initialFolderUri;
    if (cancelSaveAs) return null;
    savedAs[name] = bytes;
    return 'content://saved/$name';
  }

  final List<String> opened = [];
  @override
  Future<void> open(String fileUri, String mimeType) async => opened.add(fileUri);

  @override
  Future<String?> write(String uri, String name, Uint8List bytes) async {
    if (failWrites) throw Exception('disk full');
    writes++;
    files[name] = bytes;
    return 'content://file/$name';
  }

  bool failList = false;
  @override
  Future<List<String>> list(String uri) async {
    if (failList) throw Exception('cannot list');
    return files.keys.toList();
  }
  @override
  Future<void> delete(String uri, String name) async => files.remove(name);
  @override
  Future<Uint8List?> read(String uri, String name) async => files[name];
  @override
  Future<Uint8List?> pickFile() async => fileToPick;
}

void main() {
  late Repository repo;
  late FakeFolder folder;
  late BackupService svc;

  setUp(() async {
    repo = await openTestRepo();
    folder = FakeFolder();
    svc = BackupService(repo: repo, folder: folder);
    await svc.init();
  });

  tearDown(() async {
    await svc.flush();
    svc.dispose();
    await repo.close();
  });

  Future<Uint8List> backupOf(String cls,
      {List<String> students = const [], String? markDay, DateTime? at}) async {
    final r = await openTestRepo();
    final c = await r.addClass(cls);
    if (students.isNotEmpty) await r.addStudents(c, students);
    if (markDay != null) {
      await r.setMark((await r.students(c)).first.id, markDay, true);
    }
    final b = await encodeBackup(r, now: at);
    await r.close();
    return b;
  }

  test('changes are backed up only when the app leaves (flush), to one file',
      () async {
    await svc.chooseFolder();
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-16', true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(folder.files, isEmpty); // nothing written while in use
    expect(svc.hasPendingChanges, isTrue);

    await svc.flush(); // app goes to the background
    expect(folder.files.keys, [backupFileName]);
    final data = decodeBackup(folder.files[backupFileName]!);
    expect((data['attendance'] as List).single['present'], 1);
    expect(svc.status.value.lastBackupAt, isNotNull);
    expect(svc.hasPendingChanges, isFalse);

    // Nothing changed: leaving again writes nothing.
    final writes = folder.writes;
    await svc.flush();
    expect(folder.writes, writes);
    // A change replaces the same single file.
    await repo.addClass('Y');
    await svc.flush();
    expect(folder.files.keys, [backupFileName]);
    expect(decodeBackup(folder.files[backupFileName]!)['classes'], hasLength(2));
  });

  test('changes not yet backed up survive the app being killed', () async {
    await svc.chooseFolder();
    await repo.addClass('X');
    await Future<void>.delayed(Duration.zero); // pending flag saved
    svc.dispose(); // killed: no flush
    final svc2 = BackupService(repo: repo, folder: folder);
    await svc2.init(); // next start: written right away
    await svc2.flush();
    expect(decodeBackup(folder.files[backupFileName]!)['classes'], hasLength(1));
    svc2.dispose();
  });

  test('at start, the backup is rewritten only if it differs from the app',
      () async {
    await svc.chooseFolder();
    await repo.addClass('X');
    await svc.flush();
    Future<int> writesAtStart() async {
      final before = folder.writes;
      final s2 = BackupService(repo: repo, folder: folder);
      await s2.init();
      s2.dispose();
      return folder.writes - before;
    }

    expect(await writesAtStart(), 0); // same data: nothing written
    await repo.addClass('Y'); // e.g. killed before it was backed up
    expect(await writesAtStart(), 1);
    expect(decodeBackup(folder.files[backupFileName]!)['classes'], hasLength(2));
    folder.files.remove(backupFileName); // deleted by hand
    expect(await writesAtStart(), 1);
    folder.files[backupFileName] = Uint8List.fromList([1]); // damaged
    expect(await writesAtStart(), 1);
  });

  test('an empty app never writes a backup', () async {
    await svc.chooseFolder();
    expect(await svc.backupNow(), isTrue);
    expect(folder.files, isEmpty);
    expect(svc.status.value.lastBackupAt, isNull);
    expect(svc.status.value.running, isFalse);
  });

  test('hasData is false only for a completely empty app', () async {
    expect(await svc.hasData(), isFalse);
    await repo.addClass('X');
    expect(await svc.hasData(), isTrue);
  });

  test('failure is reported, never thrown, and retried later', () async {
    await repo.addClass('X');
    await svc.chooseFolder();
    folder.failWrites = true;
    await repo.addClass('Y');
    expect(await svc.backupNow(), isFalse);
    expect(svc.status.value.lastError, contains('disk full'));
    expect(svc.hasPendingChanges, isTrue);
    folder.failWrites = false;
    await svc.flush();
    expect(svc.status.value.lastError, isNull);
    expect(decodeBackup(folder.files[backupFileName]!)['classes'], hasLength(2));
  });

  test('summary counts and last attendance; losesDataComparedTo', () {
    final s = BackupSummary.of({
      'classes': [{}, {}],
      'students': [{}],
      'attendance': [
        {'date': '2026-12-10'},
        {'date': '2026-12-16'},
        {'date': '2026-11-01'},
      ],
    });
    expect((s.classes, s.students), (2, 1));
    expect(s.lastAttendance, DateTime(2026, 12, 16));
    BackupSummary b(int c, int st, DateTime? d) =>
        BackupSummary(classes: c, students: st, lastAttendance: d);
    final app = b(5, 181, DateTime(2026, 12, 16));
    expect(b(5, 181, DateTime(2026, 12, 16)).losesDataComparedTo(app), isFalse);
    expect(b(6, 190, DateTime(2026, 12, 17)).losesDataComparedTo(app), isFalse);
    expect(b(5, 181, DateTime(2026, 8, 12)).losesDataComparedTo(app), isTrue);
    expect(b(4, 181, DateTime(2026, 12, 16)).losesDataComparedTo(app), isTrue);
    expect(b(5, 150, DateTime(2026, 12, 16)).losesDataComparedTo(app), isTrue);
    expect(b(5, 181, null).losesDataComparedTo(app), isTrue);
  });

  test('restore from a picked file: checked first, then replaces data',
      () async {
    final c = await repo.addClass('Original');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-16', false);
    final backup = await encodeBackup(repo);
    await svc.chooseFolder();
    await repo.renameClass(c, 'Changed');

    folder.fileToPick = backup;
    final file = await svc.pickBackupFile();
    expect(await svc.matchesApp(file!), isFalse);
    expect((await repo.classes()).single.name, 'Changed'); // not yet
    expect(file.summary.lastAttendance, DateTime(2026, 12, 16));
    await svc.restoreBytes(file.bytes);
    expect((await repo.classes()).single.name, 'Original');
    expect(await repo.marks(c, '2026-12-16'), {a: false});
    // No before-restore copies; the backup file now matches the app.
    expect(folder.files.keys, [backupFileName]);
    expect((decodeBackup(folder.files[backupFileName]!)['classes'] as List)
        .single['name'], 'Original');
    expect(await svc.matchesApp(file), isTrue); // same data: nothing to do
  });

  test('pickBackupFile rejects a non-backup; cancel returns null', () async {
    folder.fileToPick = Uint8List.fromList(utf8.encode('hello'));
    await expectLater(svc.pickBackupFile(), throwsFormatException);
    folder.fileToPick = null;
    expect(await svc.pickBackupFile(), isNull);
  });

  test('restore rejects non-backups and newer formats without changing data',
      () async {
    await repo.addClass('Keep me');
    for (final bad in [
      utf8.encode('hello'),
      utf8.encode('{"app":"other","format":1,"data":{}}'),
      utf8.encode('{"app":"upasthiti","format":99,"data":{}}'),
      utf8.encode('{"app":"upasthiti","format":1,"data":{"classes":[]}}'),
    ]) {
      await expectLater(svc.restoreBytes(bad), throwsFormatException);
    }
    expect((await repo.classes()).single.name, 'Keep me');
  });

  test('app is blocked until a working folder is chosen', () async {
    expect(svc.status.value.needsFolder, isTrue);
    await svc.chooseFolder();
    expect(svc.status.value.needsFolder, isFalse);
    expect(svc.status.value.folderName, 'Drive');

    folder.accessible = false; // e.g. folder deleted / access revoked
    await svc.recheckFolder();
    expect(svc.status.value.needsFolder, isTrue);

    folder.accessible = true;
    await svc.recheckFolder();
    expect(svc.status.value.needsFolder, isFalse);
  });

  test('a failed backup re-checks access and blocks if the folder is gone',
      () async {
    await repo.addClass('X');
    await svc.chooseFolder();
    folder.failWrites = true;
    folder.accessible = false;
    expect(await svc.backupNow(), isFalse);
    expect(svc.status.value.needsFolder, isTrue);
  });

  test('saveToFolder writes into the backup folder, replacing same name',
      () async {
    await svc.chooseFolder();
    await svc.saveToFolder('a.xlsx', Uint8List.fromList([1]));
    await svc.saveToFolder('a.xlsx', Uint8List.fromList([2]));
    expect(folder.files['a.xlsx'], [2]);
  });

  group('choosing a folder that already has a backup', () {
    late Uint8List theirs;
    setUp(() async {
      theirs = await backupOf('Old class',
          students: ['A', 'B'],
          markDay: '2026-12-01',
          at: DateTime(2026, 12, 1, 9, 30));
      folder.files[backupFileName] = theirs;
    });

    test('empty app: asked before anything is written; restore', () async {
      BackupSummary? appSeen;
      FoundBackup? offered;
      await svc.chooseFolder(onBackupFound: (f, app) async {
        offered = f;
        appSeen = app;
        expect(folder.files[backupFileName], same(theirs)); // untouched
        expect(svc.status.value.needsFolder, isTrue);
        return FolderBackupChoice.restore;
      });
      expect(appSeen, isNull); // app was empty
      expect((offered!.summary.classes, offered!.summary.students), (1, 2));
      expect(offered!.createdAt, DateTime(2026, 12, 1, 9, 30));
      expect((await repo.classes()).single.name, 'Old class');
      expect(svc.status.value.needsFolder, isFalse);
    });

    test('empty app: delete and start fresh removes the backup', () async {
      folder.files['$backupFileName.123.old'] = theirs;
      folder.files['notes.txt'] = Uint8List(0);
      expect(
          await svc.chooseFolder(
              onBackupFound: (_, _) async =>
                  FolderBackupChoice.deleteAndStartFresh),
          isTrue);
      expect(folder.files.keys, ['notes.txt']);
      expect(await svc.hasData(), isFalse);
      expect(svc.status.value.needsFolder, isFalse);
    });

    test('the bug: adding data after choosing never loses the found backup',
        () async {
      // The only ways past the question are restore, delete (confirmed) or
      // cancel; cancel leaves the folder unused, so nothing is written there.
      expect(await svc.chooseFolder(onBackupFound: (_, _) async => null),
          isFalse);
      expect(svc.status.value.needsFolder, isTrue);
      await repo.addClass('New');
      await svc.flush();
      expect(folder.files[backupFileName], same(theirs));
    });

    test('app with the same data: not asked, folder used', () async {
      await repo.replaceAll(decodeBackup(theirs));
      var same = false;
      expect(
          await svc.chooseFolder(
              onBackupFound: (_, _) async => fail('should not ask'),
              onSameBackup: () => same = true),
          isTrue);
      expect(same, isTrue);
      expect(svc.status.value.needsFolder, isFalse);
      expect((await repo.classes()).single.name, 'Old class');
    });

    test('app with data: sees both sides; replace backup with app data',
        () async {
      await repo.addClass('Mine');
      BackupSummary? appSeen;
      await svc.chooseFolder(onBackupFound: (f, app) async {
        appSeen = app;
        return FolderBackupChoice.replaceBackup;
      });
      expect(appSeen!.classes, 1);
      expect((await repo.classes()).single.name, 'Mine');
      expect((decodeBackup(folder.files[backupFileName]!)['classes'] as List)
          .single['name'], 'Mine');
    });

    test('app with data: replace app data with the backup', () async {
      await repo.addClass('Mine');
      await svc.chooseFolder(
          onBackupFound: (_, _) async => FolderBackupChoice.restore);
      expect((await repo.classes()).single.name, 'Old class');
      expect(folder.files[backupFileName], isNotNull);
    });

    test('app with data: cancel keeps the old folder and both copies',
        () async {
      await repo.addClass('Mine');
      expect(await svc.chooseFolder(onBackupFound: (_, _) async => null),
          isFalse);
      expect(svc.status.value.hasFolder, isFalse);
      expect(folder.files[backupFileName], same(theirs));
      expect((await repo.classes()).single.name, 'Mine');
    });

    test('app with data: delete is never applied', () async {
      await repo.addClass('Mine');
      expect(
          await svc.chooseFolder(
              onBackupFound: (_, _) async =>
                  FolderBackupChoice.deleteAndStartFresh),
          isFalse);
      expect(folder.files[backupFileName], same(theirs));
    });

    test('re-choosing the folder already in use asks nothing', () async {
      await svc.chooseFolder(
          onBackupFound: (_, _) async => FolderBackupChoice.restore);
      var asked = false;
      await svc.chooseFolder(onBackupFound: (_, _) async {
        asked = true;
        return null;
      });
      expect(asked, isFalse);
    });
  });

  test('findBackup: damaged or missing file falls back to the newest .old',
      () async {
    folder.files[backupFileName] =
        Uint8List.fromList(utf8.encode('{"app":"upasthi')); // damaged
    folder.files['$backupFileName.100.old'] =
        await backupOf('Kept older', at: DateTime(2026, 12, 5, 8));
    folder.files['$backupFileName.200.old'] =
        await backupOf('Kept newer', at: DateTime(2026, 12, 5, 10));
    folder.files['upasthiti-backup-2026-12-04.json'] =
        await backupOf('Old daily file'); // old design: ignored
    folder.files['report.pdf.123.old'] = Uint8List(0);
    expect((await svc.findBackup('u'))!.createdAt, DateTime(2026, 12, 5, 10));

    folder.files[backupFileName] =
        await backupOf('Good', at: DateTime(2026, 12, 6));
    expect((await svc.findBackup('u'))!.createdAt, DateTime(2026, 12, 6));

    folder.files
      ..clear()
      ..[backupFileName] = encodeBackupData(
          {'classes': [], 'students': [], 'attendance': []});
    expect(await svc.findBackup('u'), isNull); // empty backups don't count
  });

  test('restore refusal message is clear', () async {
    final bad = encodeBackupData({
      'classes': [
        {'id': 1, 'name': 'X', 'archived': 0}
      ],
      'students': [
        {'id': 1, 'class_id': 1, 'name': 'A', 'roll': 1, 'archived': 0},
        {'id': 2, 'class_id': 1, 'name': 'B', 'roll': 1, 'archived': 0},
      ],
      'attendance': [],
    });
    await expectLater(
        svc.restoreBytes(bad),
        throwsA(isA<FormatException>().having(
            (e) => e.message,
            'message',
            "Can't restore this backup. It has the same roll number twice "
                'in a class. Nothing was changed.')));
  });

  test('restore refuses missing rolls and bad names with a clear reason',
      () async {
    Uint8List backupWith(Map<String, Object?> student) => encodeBackupData({
          'classes': [
            {'id': 1, 'name': 'X', 'archived': 0}
          ],
          'students': [
            {'id': 1, 'class_id': 1, 'archived': 0, ...student}
          ],
          'attendance': [],
        });
    await expectLater(
        svc.restoreBytes(backupWith({'name': 'A', 'roll': null})),
        throwsA(isA<FormatException>().having((e) => e.message, 'message',
            contains('missing or invalid roll numbers'))));
    await expectLater(
        svc.restoreBytes(backupWith({'name': '1 A', 'roll': 1})),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('invalid student names'))));
    await expectLater(
        svc.restoreBytes(backupWith({'name': 'a' * 41, 'roll': 1})),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('invalid student names'))));
  });

  test('a refused restore changes nothing in the app or the folder',
      () async {
    await svc.chooseFolder();
    await repo.addClass('Mine');
    await svc.flush();
    final before = Map.of(folder.files);
    final empty =
        encodeBackupData({'classes': [], 'students': [], 'attendance': []});
    await expectLater(svc.restoreBytes(empty), throwsFormatException);
    expect(folder.files, before);
    expect((await repo.classes()).single.name, 'Mine');
  });

  test('restored names are tidied like names typed in the app', () async {
    await svc.restoreBytes(encodeBackupData({
      'classes': [
        {'id': 1, 'name': '  11-A   Maths ', 'archived': 0}
      ],
      'students': [
        {'id': 1, 'class_id': 1, 'name': ' Aditi   Sharma ', 'roll': 1, 'archived': 0}
      ],
      'attendance': [],
    }));
    expect((await repo.classes()).single.name, '11-A Maths');
    expect((await repo.students(1)).single.name, 'Aditi Sharma');
  });

  test('hasBackupFiles: by name only, and true when in doubt', () async {
    expect(await svc.hasBackupFiles('u'), isFalse);
    folder.files['other.pdf'] = Uint8List(0);
    folder.files['upasthiti-backup-2026-12-01.json'] = Uint8List(0); // old
    expect(await svc.hasBackupFiles('u'), isFalse);
    folder.files[backupFileName] = Uint8List.fromList(utf8.encode('damaged'));
    expect(await svc.hasBackupFiles('u'), isTrue);
    folder.files.clear();
    folder.files['$backupFileName.123.old'] = Uint8List(0);
    expect(await svc.hasBackupFiles('u'), isTrue);
    folder.failList = true;
    folder.files.clear();
    expect(await svc.hasBackupFiles('u'), isTrue);
  });
}
