import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/dates.dart';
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
  late Directory tmp;
  late BackupService svc;

  setUp(() async {
    repo = await openTestRepo();
    folder = FakeFolder();
    tmp = await Directory.systemTemp.createTemp('upasthiti_test');
    svc = BackupService(
        repo: repo,
        folder: folder,
        localDir: tmp,
        debounce: const Duration(milliseconds: 10));
    await svc.init();
  });

  tearDown(() async {
    await svc.flush(); // let any pending automatic backup finish first
    svc.dispose();
    await repo.close();
    await tmp.delete(recursive: true);
  });

  test('changes trigger a debounced automatic backup to folder and local copy',
      () async {
    await svc.chooseFolder();
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-16', true);
    // Poll: the debounced backup runs a moment later (slower under load).
    for (var i = 0; i < 100 && svc.status.value.lastBackupAt == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await svc.flush();

    final bytes = folder.files[backupFileName(today())]!;
    final data = decodeBackup(bytes);
    expect((data['attendance'] as List).single['present'], 1);
    expect(File('${tmp.path}/latest.json').existsSync(), isTrue);
    expect(svc.status.value.lastBackupAt, isNotNull);
    expect(svc.status.value.lastError, isNull);
  });

  test('an empty app never overwrites an existing backup', () async {
    // e.g. reinstall, then choose the old folder to restore from.
    final real = Uint8List.fromList([1, 2, 3]);
    folder.files[backupFileName(today())] = real;
    await svc.chooseFolder();
    expect(await svc.backupNow(), isTrue);
    expect(folder.files[backupFileName(today())], same(real));
    expect(svc.status.value.lastBackupAt, isNull);
    expect(svc.status.value.running, isFalse);
  });

  test('hasData is false only for a completely empty app', () async {
    expect(await svc.hasData(), isFalse);
    await repo.addClass('X');
    expect(await svc.hasData(), isTrue);
  });

  test('without a folder, backup still writes the local copy', () async {
    await repo.addClass('X');
    expect(await svc.backupNow(), isTrue);
    expect(folder.files, isEmpty);
    expect(File('${tmp.path}/latest.json').existsSync(), isTrue);
  });

  test('failure is reported, never thrown', () async {
    await repo.addClass('X');
    await svc.chooseFolder();
    folder.failWrites = true;
    expect(await svc.backupNow(), isFalse);
    expect(svc.status.value.lastError, contains('disk full'));
    folder.failWrites = false;
    expect(await svc.backupNow(), isTrue);
    expect(svc.status.value.lastError, isNull);
  });

  test('keeps only the newest $keepBackups daily files, ignores others', () async {
    await repo.addClass('X');
    await svc.chooseFolder();
    for (var i = 1; i <= 40; i++) {
      folder.files[backupFileName(DateTime(2025, 1, i))] = Uint8List(0);
    }
    folder.files['notes.txt'] = Uint8List(0);
    await svc.backupNow();
    final backups = folder.files.keys.where(backupNamePattern.hasMatch).toList()
      ..sort();
    expect(backups, hasLength(keepBackups));
    expect(backups.last, backupFileName(today()));
    expect(folder.files.containsKey('notes.txt'), isTrue);
  });

  test('restore replaces data and keeps a safety copy', () async {
    final c = await repo.addClass('Original');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-16', false);
    final backup = await encodeBackup(repo);

    await repo.renameClass(c, 'Changed');
    folder.fileToPick = backup;
    expect(await svc.restoreFromPickedFile(), isTrue);
    expect((await repo.classes()).single.name, 'Original');
    expect(await repo.marks(c, '2026-12-16'), {a: false});
    expect(
        tmp.listSync().any((f) => f.path.contains('before-restore-')), isTrue);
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

  test('empty app: newest usable backup is offered before anything else',
      () async {
    // A real backup from an earlier day, a newer damaged one, a newer empty.
    final other = await openTestRepo();
    final cls = await other.addClass('Old class');
    await other.addStudents(cls, ['A', 'B']);
    final real = await encodeBackup(other, now: DateTime(2026, 12, 1, 9, 30));
    await other.close();
    folder.files[backupFileName(DateTime(2026, 12, 1))] = real;
    folder.files[backupFileName(DateTime(2026, 12, 2))] =
        Uint8List.fromList(utf8.encode('garbage'));
    folder.files[backupFileName(DateTime(2026, 12, 3))] = encodeBackupData(
        {'classes': [], 'students': [], 'attendance': []});

    FoundBackup? offered;
    await svc.chooseFolder(onBackupFound: (f) async {
      offered = f;
      // Nothing in the folder may have been touched yet.
      expect(folder.files[backupFileName(DateTime(2026, 12, 1))], same(real));
      expect(svc.status.value.needsFolder, isTrue);
      await svc.restoreBytes(f.bytes);
    });
    expect(offered!.classes, 1);
    expect(offered!.students, 2);
    expect(offered!.createdAt, DateTime(2026, 12, 1, 9, 30));
    expect((await repo.classes()).single.name, 'Old class');
    expect(svc.status.value.needsFolder, isFalse);
  });

  test('discovery offers a kept .old copy only when its day file is missing',
      () async {
    final other = await openTestRepo();
    await other.addClass('Kept');
    final kept = await encodeBackup(other, now: DateTime(2026, 12, 5, 8));
    await other.close();
    // Day file missing (app killed mid-swap): its .old copy is offered.
    folder.files['upasthiti-backup-2026-12-05.json.1764900000000.old'] = kept;
    // Day file present: its .old leftover is ignored (and other apps' files
    // that merely look similar are never considered).
    folder.files[backupFileName(DateTime(2026, 12, 4))] = encodeBackupData({
      'classes': [
        {'id': 1, 'name': 'Day4', 'archived': 0}
      ],
      'students': [],
      'attendance': [],
    });
    folder.files['upasthiti-backup-2026-12-04.json.1764800000000.old'] =
        Uint8List.fromList(utf8.encode('stale'));
    folder.files['report.pdf.123.old'] = Uint8List(0);

    final found = await svc.findBackup('content://tree/x');
    expect(found!.createdAt, DateTime(2026, 12, 5, 8));
    expect(found.classes, 1);
  });

  test('a damaged day file falls back to that day\'s kept copy first',
      () async {
    Future<Uint8List> backupOf(String cls, DateTime at) async {
      final r = await openTestRepo();
      await r.addClass(cls);
      final b = await encodeBackup(r, now: at);
      await r.close();
      return b;
    }

    folder.files[backupFileName(DateTime(2026, 12, 4))] =
        await backupOf('Older day', DateTime(2026, 12, 4, 9));
    folder.files[backupFileName(DateTime(2026, 12, 5))] =
        Uint8List.fromList(utf8.encode('{"app":"upasthi')); // damaged
    folder.files['upasthiti-backup-2026-12-05.json.100.old'] =
        await backupOf('Kept older', DateTime(2026, 12, 5, 8));
    folder.files['upasthiti-backup-2026-12-05.json.200.old'] =
        await backupOf('Kept newer', DateTime(2026, 12, 5, 10));

    final found = await svc.findBackup('content://tree/x');
    expect(found!.createdAt, DateTime(2026, 12, 5, 10)); // newest kept copy

    // A good day file is preferred over its .old copies.
    folder.files[backupFileName(DateTime(2026, 12, 5))] =
        await backupOf('Day file', DateTime(2026, 12, 5, 12));
    expect((await svc.findBackup('content://tree/x'))!.createdAt,
        DateTime(2026, 12, 5, 12));
  });

  test('app with data: no restore offer when choosing a folder', () async {
    await repo.addClass('Mine');
    final other = await openTestRepo();
    await other.addClass('Theirs');
    folder.files[backupFileName(DateTime(2026, 12, 1))] =
        await encodeBackup(other);
    await other.close();
    var offered = false;
    await svc.chooseFolder(onBackupFound: (_) async => offered = true);
    expect(offered, isFalse);
    expect((await repo.classes()).single.name, 'Mine');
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
  });

  test('restoring keeps a copy of the current data in the folder', () async {
    await svc.chooseFolder();
    await repo.addClass('Current');
    final other = await openTestRepo();
    await other.addClass('Other');
    final otherBytes = await encodeBackup(other);
    await other.close();

    await svc.restoreBytes(otherBytes);
    final copies = folder.files.keys
        .where((n) => n.startsWith('upasthiti-before-restore-'))
        .toList();
    expect(copies, hasLength(1));
    expect(backupNamePattern.hasMatch(copies.single), isFalse); // never pruned
    final saved = decodeBackup(folder.files[copies.single]!);
    expect((saved['classes'] as List).single['name'], 'Current');
    expect((await repo.classes()).single.name, 'Other');
  });

  test('Back up now cancels the pending automatic backup (no duplicate)',
      () async {
    final svc2 = BackupService(
        repo: repo,
        folder: folder,
        localDir: tmp,
        debounce: const Duration(milliseconds: 80));
    await svc2.init();
    await svc2.chooseFolder();
    await repo.addClass('X'); // schedules an automatic backup (both services)
    svc.dispose(); // keep only svc2 listening
    final before = folder.writes;
    await svc2.backupNow();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(folder.writes - before, 1);
    svc2.dispose();
  });

  test('a refused restore leaves no safety copies behind', () async {
    await svc.chooseFolder();
    await repo.addClass('Mine');
    final copiesBefore = folder.files.keys.length;
    final empty = encodeBackupData({'classes': [], 'students': [], 'attendance': []});
    await expectLater(svc.restoreBytes(empty), throwsFormatException);
    expect(folder.files.keys.where((n) => n.contains('before-restore')),
        isEmpty);
    expect(folder.files.keys.length, copiesBefore);
    expect(tmp.listSync().where((f) => f.path.contains('before-restore')),
        isEmpty);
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
    expect(await svc.hasBackupFiles('u'), isFalse);
    folder.files['upasthiti-backup-2026-12-01.json'] =
        Uint8List.fromList(utf8.encode('damaged'));
    expect(await svc.hasBackupFiles('u'), isTrue);
    folder.files.clear();
    folder.files['upasthiti-backup-2026-12-01.json.123.old'] = Uint8List(0);
    expect(await svc.hasBackupFiles('u'), isTrue);
    folder.failList = true;
    folder.files.clear();
    expect(await svc.hasBackupFiles('u'), isTrue);
  });

  test('cancelled pickers change nothing', () async {
    folder.fileToPick = null;
    expect(await svc.restoreFromPickedFile(), isFalse);
  });
}
