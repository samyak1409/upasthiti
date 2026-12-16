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
  Future<bool> saveAs(String name, String mimeType, Uint8List bytes,
      {String? initialFolderUri}) async {
    lastInitialUri = initialFolderUri;
    if (cancelSaveAs) return false;
    savedAs[name] = bytes;
    return true;
  }

  @override
  Future<void> write(String uri, String name, Uint8List bytes) async {
    if (failWrites) throw Exception('disk full');
    files[name] = bytes;
  }

  @override
  Future<List<String>> list(String uri) async => files.keys.toList();
  @override
  Future<void> delete(String uri, String name) async => files.remove(name);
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

  test('cancelled pickers change nothing', () async {
    folder.fileToPick = null;
    expect(await svc.restoreFromPickedFile(), isFalse);
  });
}
