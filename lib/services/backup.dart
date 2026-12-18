import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/repository.dart';

const int backupFormat = 1;
const String backupApp = 'upasthiti';

/// The single backup file in the chosen folder. It holds all data and is
/// replaced by every backup.
const String backupFileName = 'upasthiti-backup.json';

/// The previous good copy kept while the backup file is being replaced
/// (`upasthiti-backup.json.<stamp>.old`). Normally deleted moments later; if
/// the app was killed mid-swap it is the complete previous backup.
final RegExp keptOldPattern = RegExp(r'^upasthiti-backup\.json\.(\d+)\.old$');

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

/// What a backup (or the app) holds, shown before anything is replaced.
@immutable
class BackupSummary {
  const BackupSummary(
      {required this.classes, required this.students, this.lastAttendance});

  /// Summary of backup `data` (as produced by [Repository.dump]).
  factory BackupSummary.of(Map<String, Object?> data) {
    String? last;
    for (final r in (data['attendance'] as List? ?? const [])) {
      final d = r is Map ? r['date'] : null;
      if (d is String && (last == null || d.compareTo(last) > 0)) last = d;
    }
    return BackupSummary(
      classes: (data['classes'] as List? ?? const []).length,
      students: (data['students'] as List? ?? const []).length,
      lastAttendance: last == null ? null : DateTime.tryParse(last),
    );
  }

  final int classes;
  final int students;

  /// The latest day with any attendance marked, or null if none.
  final DateTime? lastAttendance;

  bool get isEmpty => classes == 0 && students == 0 && lastAttendance == null;

  /// Whether restoring [this] over [current] would likely lose data: it is
  /// older (last attendance earlier) or holds fewer classes or students.
  bool losesDataComparedTo(BackupSummary current) =>
      classes < current.classes ||
      students < current.students ||
      (current.lastAttendance != null &&
          (lastAttendance == null ||
              lastAttendance!.isBefore(current.lastAttendance!)));
}

/// A usable backup: its bytes, when it was made, and what it holds.
class FoundBackup {
  const FoundBackup(
      {required this.bytes, required this.createdAt, required this.summary});

  final Uint8List bytes;
  final DateTime? createdAt;
  final BackupSummary summary;

  /// Checks [bytes] and summarises them. Throws [FormatException] if they
  /// are not a backup this app can read.
  factory FoundBackup.read(Uint8List bytes) {
    final b = readBackup(bytes);
    final BackupSummary summary;
    try {
      summary = BackupSummary.of(b.data);
    } catch (_) {
      throw const FormatException(
          'This backup file is damaged. Nothing was changed.');
    }
    return FoundBackup(bytes: bytes, createdAt: b.createdAt, summary: summary);
  }
}

/// What to do when a just-chosen folder already holds a backup.
enum FolderBackupChoice {
  /// Replace the app's data with the folder's backup.
  restore,

  /// Delete the folder's backup (the app is empty: start fresh).
  deleteAndStartFresh,

  /// Replace the folder's backup with the app's data.
  replaceBackup,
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

/// Keeps the backup file up to date.
///
/// Changes only mark the data as changed. The backup file is written when
/// the app goes to the background or is closed ([flush], wired to the app's
/// lifecycle in app.dart), or by "Back up now". At every start the backup
/// file is compared with the app's data and rewritten if they differ
/// ([syncIfDifferent]). Each backup replaces [backupFileName] in the chosen
/// folder (safely: the old file is only swapped out once the new one is
/// complete). An empty app is never backed up.
class BackupService {
  BackupService({required this.repo, required this.folder});

  final Repository repo;
  final BackupFolder folder;

  final ValueNotifier<BackupStatus> status =
      ValueNotifier(const BackupStatus());

  bool _dirty = false;
  Future<void>? _inFlight;

  /// Whether there are changes not yet in the backup file.
  bool get hasPendingChanges => _dirty;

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
    if (!status.value.needsFolder) await syncIfDifferent();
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

  /// Run at app start (when the folder is usable): if the app has
  /// data and the folder's backup file is missing or doesn't hold exactly
  /// the same data (e.g. the app was killed before it could back up), the
  /// backup is written now. Never throws.
  Future<void> syncIfDifferent() async {
    final uri = status.value.folderUri;
    if (uri == null) return;
    try {
      final data = await repo.dump();
      if (_isEmpty(data)) return;
      final bytes = await folder.read(uri, backupFileName);
      if (bytes != null && _sameData(decodeBackup(bytes), data)) return;
    } catch (_) {
      // Unreadable or damaged backup: replace it with the app's data.
    }
    await backupNow();
  }

  static bool _sameData(Map<String, Object?> a, Map<String, Object?> b) =>
      jsonEncode(a) == jsonEncode(b);

  void dispose() {
    repo.removeListener(_onDataChanged);
  }

  void _onDataChanged() => _dirty = true;

  /// Writes the backup if anything changed (called when the app is leaving
  /// the screen), and waits for a running one.
  Future<void> flush() async {
    if (_dirty) {
      await backupNow();
    } else {
      await _inFlight;
    }
  }

  /// Chooses (or changes) the backup folder and backs up immediately.
  /// Returns false if nothing changed (picker or dialog cancelled).
  ///
  /// If the folder already holds a backup (and isn't the current folder),
  /// [onBackupFound] decides what happens before anything is written:
  /// restore it, delete it (only offered when the app is empty) or replace
  /// it with the app's data. `app` (what the app holds) is null when it has no data.
  /// A null answer cancels: the folder is not used. Not asked when the
  /// backup holds exactly the app's data ([onSameBackup] is called).
  Future<bool> chooseFolder(
      {Future<FolderBackupChoice?> Function(
              FoundBackup found, BackupSummary? app)?
          onBackupFound,
      void Function()? onSameBackup}) async {
    final uri = await folder.pickFolder();
    if (uri == null) return false;
    String? name;
    try {
      name = await folder.folderName(uri);
    } catch (_) {}
    final sameFolder = uri == status.value.folderUri;
    if (name != null && !sameFolder) {
      final found = await findBackup(uri);
      final data = await repo.dump();
      // A backup with exactly the app's data needs no choice: just use it.
      final same =
          found != null && _sameData(decodeBackup(found.bytes), data);
      if (same) onSameBackup?.call();
      if (found != null && !same) {
        final app = _isEmpty(data) ? null : BackupSummary.of(data);
        final choice = await onBackupFound?.call(found, app);
        switch (choice) {
          case null:
            return false;
          case FolderBackupChoice.restore:
            // Backed up below, once the new folder is in use.
            await _replaceAllWithMessages(decodeBackup(found.bytes));
          case FolderBackupChoice.deleteAndStartFresh:
            if (app != null) return false; // only for an empty app
            await _deleteBackupFiles(uri);
          case FolderBackupChoice.replaceBackup:
            break; // the backup below replaces it
        }
      }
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

  /// Deletes the backup file and any kept .old copies of it.
  Future<void> _deleteBackupFiles(String uri) async {
    for (final n in await folder.list(uri)) {
      if (n == backupFileName || keptOldPattern.hasMatch(n)) {
        await folder.delete(uri, n);
      }
    }
  }

  /// Whether the folder holds a backup file at all (or a kept .old copy),
  /// judged by name only, without reading it. Returns true when the folder
  /// can't be listed, so callers that must not overwrite a backup refuse
  /// whenever in doubt.
  Future<bool> hasBackupFiles(String uri) async {
    try {
      return (await folder.list(uri))
          .any((n) => n == backupFileName || keptOldPattern.hasMatch(n));
    } catch (_) {
      return true;
    }
  }

  /// The folder's backup if it can be read and isn't empty, or null. If the
  /// backup file is missing or damaged, the newest complete .old copy (left
  /// if the app was killed while replacing it) is used instead.
  Future<FoundBackup?> findBackup(String uri) async {
    final List<String> names;
    try {
      final all = await folder.list(uri);
      final olds = all.where(keptOldPattern.hasMatch).toList()
        ..sort((a, b) => _oldStamp(b).compareTo(_oldStamp(a)));
      names = [if (all.contains(backupFileName)) backupFileName, ...olds];
    } catch (_) {
      return null;
    }
    for (final n in names) {
      try {
        final bytes = await folder.read(uri, n);
        if (bytes == null) continue;
        final found = FoundBackup.read(bytes);
        if (found.summary.isEmpty) continue;
        return found;
      } catch (_) {
        continue; // damaged: try the next copy
      }
    }
    return null;
  }

  static int _oldStamp(String name) =>
      int.parse(keptOldPattern.firstMatch(name)!.group(1)!);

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
      status.value = status.value.copyWith(running: true);
      String? error;
      try {
        final data = await repo.dump();
        // Never write a backup of an empty app: it holds nothing worth
        // keeping and would replace a real backup.
        if (!_isEmpty(data)) {
          final bytes = encodeBackupData(data);
          final uri = status.value.folderUri;
          if (uri != null) {
            await folder.write(uri, backupFileName, bytes);
            wrote = true;
          }
        }
        ok = true;
      } catch (e) {
        error = 'Last backup failed: ${_message(e)}';
      }
      if (!ok || (!wrote && status.value.folderUri == null)) {
        _dirty = true; // still to be written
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

  /// What the app holds now.
  Future<BackupSummary> currentSummary() async =>
      BackupSummary.of(await repo.dump());

  /// Whether [file] holds exactly the app's current data (restoring it
  /// would change nothing).
  Future<bool> matchesApp(FoundBackup file) async =>
      _sameData(decodeBackup(file.bytes), await repo.dump());

  static bool _isEmpty(Map<String, Object?> data) =>
      (data['classes'] as List).isEmpty &&
      (data['students'] as List).isEmpty &&
      (data['attendance'] as List).isEmpty;

  /// Lets the user pick a backup file and checks it. Returns null if the
  /// user cancelled; throws [FormatException] for a file that isn't a
  /// usable backup. Nothing is changed.
  Future<FoundBackup?> pickBackupFile() async {
    final bytes = await folder.pickFile();
    if (bytes == null) return null;
    return FoundBackup.read(bytes);
  }

  /// Replaces all data with the backup in [bytes], then backs up right away
  /// so the backup file matches. Throws [FormatException] (changing
  /// nothing) if the backup can't be restored.
  Future<void> restoreBytes(List<int> bytes) async {
    await _replaceAllWithMessages(decodeBackup(bytes));
    if (status.value.folderUri != null) await backupNow();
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

  static String _message(Object e) =>
      e is PlatformException ? (e.message ?? e.code) : e.toString();
}
