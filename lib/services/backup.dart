import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/dates.dart';
import '../data/repository.dart';

const int backupFormat = 1;
const String backupApp = 'upasthiti';

/// Number of daily backup files kept in the chosen folder.
const int keepBackups = 30;

final RegExp backupNamePattern =
    RegExp(r'^upasthiti-backup-\d{4}-\d{2}-\d{2}\.json$');

/// The previous good copy kept while a backup file is being replaced
/// (`<backup name>.<stamp>.old`). Normally deleted moments later; if the app
/// was killed mid-swap it is the complete copy of that day.
final RegExp keptOldPattern =
    RegExp(r'^(upasthiti-backup-\d{4}-\d{2}-\d{2}\.json)\.(\d+)\.old$');

String backupFileName(DateTime day) => 'upasthiti-backup-${dayKey(day)}.json';

/// Safety copy written before a restore. Not matched by [backupNamePattern],
/// so it is never pruned or offered automatically.
String beforeRestoreFileName(DateTime t) =>
    'upasthiti-before-restore-${dayKey(t)}-'
    '${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}'
    '${t.second.toString().padLeft(2, '0')}.json';

/// Serialises all data to backup JSON bytes.
Future<Uint8List> encodeBackup(Repository repo, {DateTime? now}) async =>
    encodeBackupData(await repo.dump(), now: now);

Uint8List encodeBackupData(Map<String, Object?> data, {DateTime? now}) {
  final doc = {
    'app': backupApp,
    'format': backupFormat,
    'createdAt': (now ?? DateTime.now()).toIso8601String(),
    'data': data,
  };
  return Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent(' ').convert(doc)));
}

/// Validates backup bytes and returns the `data` part, or throws a
/// [FormatException] with a human-readable message.
Map<String, Object?> decodeBackup(List<int> bytes) => readBackup(bytes).data;

/// Like [decodeBackup], also returning when the backup was made.
({Map<String, Object?> data, DateTime? createdAt}) readBackup(List<int> bytes) {
  Object? doc;
  try {
    doc = jsonDecode(utf8.decode(bytes));
  } catch (_) {
    throw const FormatException('This file is not an Upasthiti backup.');
  }
  if (doc is! Map || doc['app'] != backupApp || doc['data'] is! Map) {
    throw const FormatException('This file is not an Upasthiti backup.');
  }
  final format = doc['format'];
  if (format is! int || format > backupFormat) {
    throw const FormatException(
        'This backup was made by a newer version of the app. Update the app first.');
  }
  return (
    data: (doc['data'] as Map).cast<String, Object?>(),
    createdAt: doc['createdAt'] is String
        ? DateTime.tryParse(doc['createdAt'] as String)
        : null,
  );
}

/// A usable backup found in the backup folder.
class FoundBackup {
  const FoundBackup({
    required this.bytes,
    required this.createdAt,
    required this.classes,
    required this.students,
  });

  final Uint8List bytes;
  final DateTime? createdAt;
  final int classes;
  final int students;
}

/// Where backups go. On Android this is a user-picked folder accessed via
/// the Storage Access Framework (see MainActivity.kt).
abstract class BackupFolder {
  Future<String?> pickFolder();
  Future<String?> folderName(String uri);
  /// Writes (or safely replaces) a file; returns its content URI.
  Future<String?> write(String uri, String name, Uint8List bytes);
  Future<List<String>> list(String uri);
  Future<void> delete(String uri, String name);

  /// Reads a file from the folder (null if it doesn't exist).
  Future<Uint8List?> read(String uri, String name);
  Future<Uint8List?> pickFile();

  /// Opens Android's "Save as" screen (starting in [initialFolderUri] when
  /// possible) and writes [bytes] to the chosen file.
  /// Returns the saved file's content URI, or null if the user cancelled.
  Future<String?> saveAs(String name, String mimeType, Uint8List bytes,
      {String? initialFolderUri});

  /// Opens a saved file in an app that can show it (e.g. an Excel viewer).
  Future<void> open(String fileUri, String mimeType);
}

class AndroidBackupFolder implements BackupFolder {
  static const _ch = MethodChannel('upasthiti/storage');

  @override
  Future<String?> pickFolder() => _ch.invokeMethod<String>('pickFolder');

  @override
  Future<String?> folderName(String uri) =>
      _ch.invokeMethod<String>('folderName', {'uri': uri});

  @override
  Future<String?> write(String uri, String name, Uint8List bytes) =>
      _ch.invokeMethod<String>(
          'writeFile', {'uri': uri, 'name': name, 'bytes': bytes});

  @override
  Future<List<String>> list(String uri) async =>
      (await _ch.invokeListMethod<String>('listFiles', {'uri': uri})) ?? [];

  @override
  Future<void> delete(String uri, String name) =>
      _ch.invokeMethod('deleteFile', {'uri': uri, 'name': name});

  @override
  Future<Uint8List?> read(String uri, String name) =>
      _ch.invokeMethod<Uint8List>('readFile', {'uri': uri, 'name': name});

  @override
  Future<Uint8List?> pickFile() => _ch.invokeMethod<Uint8List>('pickFile');

  @override
  Future<String?> saveAs(String name, String mimeType, Uint8List bytes,
          {String? initialFolderUri}) =>
      _ch.invokeMethod<String>('saveAs', {
        'name': name,
        'mime': mimeType,
        'bytes': bytes,
        'initialUri': initialFolderUri,
      });

  @override
  Future<void> open(String fileUri, String mimeType) =>
      _ch.invokeMethod('openFile', {'uri': fileUri, 'mime': mimeType});
}

/// Snapshot of backup state for the UI.
@immutable
class BackupStatus {
  const BackupStatus({
    this.folderUri,
    this.folderName,
    this.folderAccessible = false,
    this.lastBackupAt,
    this.lastError,
    this.running = false,
  });

  final String? folderUri;
  final String? folderName;

  /// The folder exists and the app still has permission to write to it.
  final bool folderAccessible;
  final DateTime? lastBackupAt;
  final String? lastError;
  final bool running;

  bool get hasFolder => folderUri != null;

  /// The app must not be used until a working backup folder is chosen.
  bool get needsFolder => folderUri == null || !folderAccessible;

  BackupStatus copyWith({
    String? folderName,
    bool? folderAccessible,
    DateTime? lastBackupAt,
    String? lastError,
    bool clearError = false,
    bool? running,
  }) =>
      BackupStatus(
        folderUri: folderUri,
        folderName: folderName ?? this.folderName,
        folderAccessible: folderAccessible ?? this.folderAccessible,
        lastBackupAt: lastBackupAt ?? this.lastBackupAt,
        lastError: clearError ? null : (lastError ?? this.lastError),
        running: running ?? this.running,
      );
}

/// Keeps backups up to date automatically.
///
/// Every data change schedules a backup a few seconds later (debounced, so
/// marking 40 students writes one backup, not 40). Pending backups are also
/// flushed when the app goes to the background. Each backup:
///   1. always writes `latest.json` in the app's private storage, and
///   2. if a folder was chosen, writes `upasthiti-backup-<today>.json` there
///      (one file per day, overwritten during the day), keeping the newest
///      [keepBackups] files.
class BackupService {
  BackupService({
    required this.repo,
    required this.folder,
    required this.localDir,
    this.debounce = const Duration(seconds: 4),
  });

  final Repository repo;
  final BackupFolder folder;

  /// App-private directory for the local safety copy.
  final Directory localDir;
  final Duration debounce;

  final ValueNotifier<BackupStatus> status =
      ValueNotifier(const BackupStatus());

  Timer? _timer;
  bool _dirty = false;
  Future<void>? _inFlight;

  static const _kFolder = 'backup_folder_uri';
  static const _kLast = 'last_backup_at';
  static const _kError = 'last_backup_error';

  Future<void> init() async {
    final uri = await repo.getMeta(_kFolder);
    final last = await repo.getMeta(_kLast);
    status.value = BackupStatus(
      folderUri: uri,
      lastBackupAt: last == null ? null : DateTime.tryParse(last),
      lastError: await repo.getMeta(_kError),
    );
    await recheckFolder();
    repo.addListener(_onDataChanged);
  }

  /// Checks that the chosen folder still exists and is writable, updating
  /// [BackupStatus.folderAccessible] (and so whether the app is blocked).
  /// Called at start-up, when the app returns to the foreground, and after
  /// a failed backup.
  Future<void> recheckFolder() async {
    final uri = status.value.folderUri;
    if (uri == null) return;
    String? name;
    try {
      name = await folder.folderName(uri);
    } catch (_) {}
    status.value = status.value.copyWith(
      folderName: name,
      folderAccessible: name != null,
    );
  }

  void dispose() {
    _timer?.cancel();
    repo.removeListener(_onDataChanged);
  }

  void _onDataChanged() {
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(debounce, () => backupNow());
  }

  /// Runs a pending automatic backup right away (e.g. app is closing).
  Future<void> flush() async {
    if (_dirty) {
      _timer?.cancel();
      await backupNow();
    } else {
      await _inFlight;
    }
  }

  /// Chooses (or changes) the backup folder and backs up immediately.
  /// Returns false if the user cancelled.
  ///
  /// If the app has no data yet and the folder holds a backup (e.g. after a
  /// reinstall or on a new phone), [onBackupFound] is called with the newest
  /// usable one before the folder is put to use, so the user can restore it
  /// first. Nothing in the folder is overwritten before that.
  Future<bool> chooseFolder(
      {Future<void> Function(FoundBackup found)? onBackupFound}) async {
    final uri = await folder.pickFolder();
    if (uri == null) return false;
    String? name;
    try {
      name = await folder.folderName(uri);
    } catch (_) {}
    if (name != null && onBackupFound != null && !await hasData()) {
      final found = await findBackup(uri);
      if (found != null) await onBackupFound(found);
    }
    await repo.setMeta(_kFolder, uri);
    // One update with the final state, so the app never flickers to the
    // setup screen while a new folder is being checked.
    status.value = BackupStatus(
      folderUri: uri,
      folderName: name,
      folderAccessible: name != null,
      lastBackupAt: status.value.lastBackupAt,
    );
    if (name != null) await backupNow();
    return true;
  }

  /// Whether the folder holds any backup file at all (a day file or a kept
  /// .old copy), judged by name only, without reading it. Returns true when
  /// the folder can't be listed, so callers that must not overwrite backups
  /// refuse whenever in doubt.
  Future<bool> hasBackupFiles(String uri) async {
    try {
      return (await folder.list(uri)).any(
          (n) => backupNamePattern.hasMatch(n) || keptOldPattern.hasMatch(n));
    } catch (_) {
      return true;
    }
  }

  /// The newest backup in the folder that can be read and isn't empty, or
  /// null. Damaged or empty files are skipped.
  Future<FoundBackup?> findBackup(String uri) async {
    final List<String> names;
    try {
      // Day files and their kept .old copies (left if the app was killed
      // mid-swap). Order: newest day first; within a day, the day file
      // first, then its .old copies newest first, so a damaged or missing
      // day file falls back to that day's complete copy before an older day.
      names = (await folder.list(uri))
          .where((n) => backupNamePattern.hasMatch(n) || keptOldPattern.hasMatch(n))
          .toList()
        ..sort((a, b) {
          // Both start with "upasthiti-backup-yyyy-MM-dd".
          final byDay = b.substring(17, 27).compareTo(a.substring(17, 27));
          if (byDay != 0) return byDay;
          final sa = _oldStamp(a), sb = _oldStamp(b);
          if (sa == null) return sb == null ? 0 : -1;
          if (sb == null) return 1;
          return sb.compareTo(sa);
        });
    } catch (_) {
      return null;
    }
    for (final n in names) {
      try {
        final bytes = await folder.read(uri, n);
        if (bytes == null) continue;
        final b = readBackup(bytes);
        final classes = (b.data['classes'] as List).length;
        if (classes == 0) continue;
        return FoundBackup(
          bytes: bytes,
          createdAt: b.createdAt,
          classes: classes,
          students: (b.data['students'] as List).length,
        );
      } catch (_) {
        continue; // damaged: try an older one
      }
    }
    return null;
  }

  /// The stamp of a kept .old copy, or null for a normal day file.
  static int? _oldStamp(String name) {
    final m = keptOldPattern.firstMatch(name);
    return m == null ? null : int.parse(m.group(2)!);
  }

  /// Writes an exported file straight into the backup folder (replacing a
  /// file of the same name) and returns its content URI. Throws if the
  /// folder is not usable.
  Future<String?> saveToFolder(String name, Uint8List bytes) async {
    final uri = status.value.folderUri;
    if (uri == null) throw StateError('No backup folder chosen.');
    try {
      return await folder.write(uri, name, bytes);
    } catch (_) {
      await recheckFolder();
      rethrow;
    }
  }

  /// Writes a backup now. Never throws; failures are recorded in [status].
  /// Returns true on success.
  Future<bool> backupNow() async {
    // Serialise: wait for a running backup, then run again with fresh data.
    while (_inFlight != null) {
      await _inFlight;
    }
    var ok = false;
    var wrote = false;
    final run = () async {
      _dirty = false;
      // This backup covers any pending change; don't run it again later.
      _timer?.cancel();
      status.value = status.value.copyWith(running: true);
      String? error;
      try {
        final data = await repo.dump();
        // Never write a backup of an empty app. It holds nothing worth
        // keeping and would overwrite today's real backup, e.g. right after
        // a reinstall when the old folder is chosen again to restore from.
        if (!_isEmpty(data)) {
          final bytes = encodeBackupData(data);
          await _writeLocal('latest.json', bytes);
          final uri = status.value.folderUri;
          if (uri != null) {
            await folder.write(uri, backupFileName(today()), bytes);
            await _prune(uri);
          }
          wrote = true;
        }
        ok = true;
      } catch (e) {
        error = 'Last backup failed: ${_message(e)}';
      }
      final now = DateTime.now();
      if (wrote) await repo.setMeta(_kLast, now.toIso8601String());
      await repo.setMeta(_kError, error);
      status.value = status.value.copyWith(
        lastBackupAt: wrote ? now : null,
        lastError: error,
        clearError: error == null,
        running: false,
      );
      if (!ok) await recheckFolder();
    }();
    _inFlight = run;
    try {
      await run;
    } finally {
      _inFlight = null;
    }
    return ok;
  }

  /// Whether the app has anything worth backing up.
  Future<bool> hasData() => repo.hasAnyData();

  static bool _isEmpty(Map<String, Object?> data) =>
      (data['classes'] as List).isEmpty &&
      (data['students'] as List).isEmpty &&
      (data['attendance'] as List).isEmpty;

  Future<void> _prune(String uri) async {
    final names = (await folder.list(uri))
        .where(backupNamePattern.hasMatch)
        .toList()
      ..sort(); // date in name => chronological
    for (var i = 0; i < names.length - keepBackups; i++) {
      await folder.delete(uri, names[i]);
    }
  }

  /// Lets the user pick a backup file and replaces all data with it.
  /// A safety copy of the current data is saved first.
  /// Returns false if the user cancelled; throws [FormatException] for a
  /// bad file.
  Future<bool> restoreFromPickedFile() async {
    final bytes = await folder.pickFile();
    if (bytes == null) return false;
    await restoreBytes(bytes);
    return true;
  }

  /// Replaces all data with the backup in [bytes]. If the app has data, a
  /// copy of it is saved first, both privately and as
  /// `upasthiti-before-restore-<date>-<time>.json` in the backup folder, so
  /// restoring the wrong file can be undone with "Restore from backup file"
  /// (automatic backups would otherwise overwrite today's file with it).
  Future<void> restoreBytes(List<int> bytes) async {
    final data = decodeBackup(bytes);
    final currentData = await repo.dump();
    String? localCopy, folderCopy;
    final uri = status.value.folderUri;
    if (!_isEmpty(currentData)) {
      final now = DateTime.now();
      final current = encodeBackupData(currentData, now: now);
      localCopy = 'before-restore-${now.millisecondsSinceEpoch}.json';
      await _writeLocal(localCopy, current);
      if (uri != null) {
        try {
          await folder.write(uri, beforeRestoreFileName(now), current);
          folderCopy = beforeRestoreFileName(now);
        } catch (_) {
          // The private copy above still exists; don't block the restore.
        }
      }
    }
    try {
      await _replaceAllWithMessages(data);
    } catch (_) {
      // Nothing was changed, so the safety copies aren't needed.
      if (localCopy != null) {
        try {
          await File('${localDir.path}/$localCopy').delete();
        } catch (_) {}
      }
      if (uri != null && folderCopy != null) {
        try {
          await folder.delete(uri, folderCopy);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Runs [Repository.replaceAll], turning its errors into clear messages.
  Future<void> _replaceAllWithMessages(Map<String, Object?> data) async {
    try {
      await repo.replaceAll(data);
    } on FormatException catch (e) {
      throw FormatException("Can't restore this backup. ${e.message} "
          'Nothing was changed.');
    } catch (_) {
      throw const FormatException(
          'This backup file is damaged. Nothing was changed.');
    }
  }

  Future<void> _writeLocal(String name, Uint8List bytes) async {
    await localDir.create(recursive: true);
    // Write to a temp file then rename, so a crash never leaves a half file.
    final tmp = File('${localDir.path}/$name.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename('${localDir.path}/$name');
  }

  static String _message(Object e) =>
      e is PlatformException ? (e.message ?? e.code) : e.toString();
}
