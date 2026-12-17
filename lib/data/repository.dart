import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'dates.dart';
import 'models.dart';
import 'roll_rules.dart';
import 'student_list_parser.dart';

/// Single source of truth for all app data, backed by SQLite.
///
/// Every mutation is written to disk before the returned Future completes
/// (there is no in-memory "unsaved" state anywhere in the app), and then
/// [notifyListeners] fires so screens refresh and the backup service can
/// schedule an automatic backup.
class Repository extends ChangeNotifier {
  Repository._(this._db);

  final Database _db;

  static const int schemaVersion = 1;
  static const String _orderStudents =
      'roll, name COLLATE NOCASE, id';

  /// Opens (creating if needed) the database at [path].
  /// Pass [factory] in tests (sqflite_common_ffi); the app uses the default.
  static Future<Repository> open(String path,
      {DatabaseFactory? factory, bool singleInstance = true}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: singleInstance,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => _createSchema(db),
      ),
    );
    return Repository._(db);
  }

  static Future<void> _createSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE classes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE students (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        class_id INTEGER NOT NULL REFERENCES classes(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        roll INTEGER NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE attendance (
        student_id INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
        date TEXT NOT NULL,
        present INTEGER NOT NULL,
        PRIMARY KEY (student_id, date)
      )''');
    await db.execute('CREATE INDEX idx_students_class ON students(class_id)');
    await db.execute('CREATE INDEX idx_attendance_date ON attendance(date)');
    await db.execute('''
      CREATE TABLE meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )''');
  }

  Future<void> close() => _db.close();

  // ---------------------------------------------------------------- classes

  Future<List<SchoolClass>> classes({bool archived = false}) async {
    final rows = await _db.query(
      'classes',
      where: 'archived = ?',
      whereArgs: [archived ? 1 : 0],
      orderBy: 'name COLLATE NOCASE, id',
    );
    return rows.map(_classFromRow).toList();
  }

  Future<SchoolClass?> classById(int id) async {
    final rows = await _db.query('classes', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _classFromRow(rows.first);
  }

  /// Names of current (not archived) classes, lower-cased, so two current
  /// classes can never look the same. [exceptId] leaves one class out.
  Future<Set<String>> classNamesInUse({int? exceptId}) =>
      _classNamesInUse(_db, exceptId: exceptId);

  static Future<Set<String>> _classNamesInUse(DatabaseExecutor db,
      {int? exceptId}) async {
    final rows = await db.query('classes',
        columns: ['name'],
        where: 'archived = 0 AND id != ?',
        whereArgs: [exceptId ?? -1]);
    return {for (final r in rows) (r['name'] as String).toLowerCase()};
  }

  /// Longest class name allowed (keeps names short on screen and in
  /// Excel file names).
  static const int maxClassName = 20;

  /// The problem with [name] as a current class's name, or null if fine.
  static String? classNameProblem(String name, Set<String> inUse) {
    final n = _clean(name);
    if (n.isEmpty) return 'Class name is required.';
    if (n.runes.length > maxClassName) {
      return 'Class name can be at most $maxClassName characters.';
    }
    if (inUse.contains(n.toLowerCase())) return 'A class with this name already exists.';
    return null;
  }

  static Future<void> _checkClassName(DatabaseExecutor db, String name,
      {int? exceptId}) async {
    final p =
        classNameProblem(name, await _classNamesInUse(db, exceptId: exceptId));
    if (p != null) throw FormatException(p);
  }

  Future<int> addClass(String name) async {
    late int id;
    await _db.transaction((txn) async {
      await _checkClassName(txn, name);
      id = await txn.insert('classes', {'name': _clean(name)});
    });
    notifyListeners();
    return id;
  }

  Future<void> renameClass(int id, String name) async {
    await _db.transaction((txn) async {
      await _checkClassName(txn, name, exceptId: id);
      await txn.update('classes', {'name': _clean(name)},
          where: 'id = ?', whereArgs: [id]);
    });
    notifyListeners();
  }

  /// Restoring (archived = false) fails with a [FormatException] if a
  /// current class already has the same name. Pass [newName] to restore the
  /// class under a different name (checked the same way).
  Future<void> setClassArchived(int id, bool archived,
      {String? newName}) async {
    await _db.transaction((txn) async {
      if (!archived) {
        final rows = await txn.query('classes',
            columns: ['name'], where: 'id = ?', whereArgs: [id]);
        if (rows.isEmpty) return;
        await _checkClassName(txn, newName ?? rows.first['name'] as String,
            exceptId: id);
        if (newName != null) {
          await txn.update('classes', {'name': _clean(newName)},
              where: 'id = ?', whereArgs: [id]);
        }
      }
      await txn.update('classes', {'archived': archived ? 1 : 0},
          where: 'id = ?', whereArgs: [id]);
    });
    notifyListeners();
  }

  /// Permanently deletes a class with all its students and attendance.
  Future<void> deleteClass(int id) async {
    await _db.delete('classes', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  // --------------------------------------------------------------- students

  Future<List<Student>> students(int classId, {bool archived = false}) async {
    final rows = await _db.query(
      'students',
      where: 'class_id = ? AND archived = ?',
      whereArgs: [classId, archived ? 1 : 0],
      orderBy: _orderStudents,
    );
    return rows.map(_studentFromRow).toList();
  }

  /// Roll numbers used by the class's current students: roll -> name.
  /// [exceptId] leaves one student out (the one being edited/restored).
  Future<Map<int, String>> rollsInUse(int classId, {int? exceptId}) =>
      _rollsInUse(_db, classId, exceptId: exceptId);

  static Future<Map<int, String>> _rollsInUse(DatabaseExecutor db, int classId,
      {int? exceptId}) async {
    final rows = await db.query(
      'students',
      columns: ['roll', 'name'],
      where: 'class_id = ? AND archived = 0 AND id != ?',
      whereArgs: [classId, exceptId ?? -1],
    );
    return {for (final r in rows) r['roll'] as int: r['name'] as String};
  }

  /// Throws [RollNumberException] if the roll rules (see roll_rules.dart)
  /// would be broken.
  static Future<void> _checkRolls(
      DatabaseExecutor db, int classId, List<int?> rolls,
      {int? exceptId}) async {
    final problems = rollProblems(
        rolls, await _rollsInUse(db, classId, exceptId: exceptId));
    if (problems.isNotEmpty) throw RollNumberException(problems.first);
  }

  static Future<int> _maxRoll(DatabaseExecutor db, int classId) async {
    final r = await db.rawQuery(
        'SELECT MAX(roll) AS m FROM students WHERE class_id = ?', [classId]);
    return (r.first['m'] as int?) ?? 0;
  }

  static void _checkName(String name) {
    final p = nameProblem(name);
    if (p != null) throw FormatException(p);
  }

  /// Adds one student. Without [roll], the next number is used.
  Future<int> addStudent(int classId, String name, {int? roll}) async {
    _checkName(name);
    late int id;
    await _db.transaction((txn) async {
      final r = roll ?? await _maxRoll(txn, classId) + 1;
      await _checkRolls(txn, classId, [r]);
      id = await txn.insert('students', {
        'class_id': classId,
        'name': _clean(name),
        'roll': r,
      });
    });
    notifyListeners();
    return id;
  }

  /// Adds students in the given order, numbered from the next free roll
  /// number (after the highest ever used in the class, so a removed
  /// student's number is not silently reused). All or nothing.
  Future<void> addStudents(int classId, List<String> names) async {
    if (names.isEmpty) return;
    names.forEach(_checkName);
    await _db.transaction((txn) async {
      final first = await _maxRoll(txn, classId) + 1;
      final rolls = [for (var i = 0; i < names.length; i++) first + i];
      await _checkRolls(txn, classId, rolls);
      final batch = txn.batch();
      for (var i = 0; i < names.length; i++) {
        batch.insert('students', {
          'class_id': classId,
          'name': _clean(names[i]),
          'roll': rolls[i],
        });
      }
      await batch.commit(noResult: true);
    });
    notifyListeners();
  }

  Future<void> updateStudent(int id, {required String name, required int roll}) async {
    _checkName(name);
    await _db.transaction((txn) async {
      final rows = await txn.query('students',
          columns: ['class_id', 'archived'], where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      // Removed students don't hold a number, so only check current ones.
      if (rows.first['archived'] == 0) {
        await _checkRolls(txn, rows.first['class_id'] as int, [roll],
            exceptId: id);
      } else if (rollProblem(roll, const {}) case final p?) {
        throw RollNumberException(p);
      }
      await txn.update('students', {'name': _clean(name), 'roll': roll},
          where: 'id = ?', whereArgs: [id]);
    });
    notifyListeners();
  }

  /// Archiving hides a student from daily marking but keeps their history.
  /// Restoring (archived = false) fails with [RollNumberException] if the
  /// student's roll number has meanwhile been given to someone else. Pass
  /// [newRoll] to restore the student with a different roll number.
  Future<void> setStudentArchived(int id, bool archived, {int? newRoll}) async {
    await _db.transaction((txn) async {
      if (!archived) {
        final rows = await txn.query('students',
            columns: ['class_id', 'roll'], where: 'id = ?', whereArgs: [id]);
        if (rows.isEmpty) return;
        final r = rows.first;
        final taken = await _rollsInUse(txn, r['class_id'] as int, exceptId: id);
        if (rollProblem(newRoll ?? r['roll'] as int, taken) case final p?) {
          throw RollNumberException(p);
        }
        if (newRoll != null) {
          await txn.update('students', {'roll': newRoll},
              where: 'id = ?', whereArgs: [id]);
        }
      }
      await txn.update('students', {'archived': archived ? 1 : 0},
          where: 'id = ?', whereArgs: [id]);
    });
    notifyListeners();
  }

  /// Permanently deletes a student and all their attendance.
  Future<void> deleteStudent(int id) async {
    await _db.delete('students', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  /// Highest roll number in the class (active or archived), or 0.
  Future<int> maxRoll(int classId) => _maxRoll(_db, classId);

  // ------------------------------------------------------------- attendance

  /// Students to show on the marking screen for [date]: all active students,
  /// plus archived ones who already have a mark that day (so an old day
  /// still shows everyone who was marked on it).
  Future<List<Student>> studentsForDay(int classId, String date) async {
    final rows = await _db.rawQuery('''
      SELECT * FROM students
      WHERE class_id = ?
        AND (archived = 0 OR id IN (SELECT student_id FROM attendance WHERE date = ?))
      ORDER BY $_orderStudents''', [classId, date]);
    return rows.map(_studentFromRow).toList();
  }

  /// Marks for one class on one day: studentId -> present?
  Future<Map<int, bool>> marks(int classId, String date) async {
    final rows = await _db.rawQuery('''
      SELECT a.student_id, a.present FROM attendance a
      JOIN students s ON s.id = a.student_id
      WHERE s.class_id = ? AND a.date = ?''', [classId, date]);
    return {
      for (final r in rows) r['student_id'] as int: (r['present'] as int) == 1,
    };
  }

  /// Sets ([present] true/false) or clears ([present] null) one mark.
  Future<void> setMark(int studentId, String date, bool? present) async {
    if (present == null) {
      await _db.delete('attendance',
          where: 'student_id = ? AND date = ?', whereArgs: [studentId, date]);
    } else {
      await _db.insert(
        'attendance',
        {'student_id': studentId, 'date': date, 'present': present ? 1 : 0},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    notifyListeners();
  }

  /// Writes many marks for one day atomically. A null value clears the mark.
  Future<void> setMarks(String date, Map<int, bool?> marks) async {
    if (marks.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      marks.forEach((studentId, present) {
        if (present == null) {
          batch.delete('attendance',
              where: 'student_id = ? AND date = ?',
              whereArgs: [studentId, date]);
        } else {
          batch.insert(
            'attendance',
            {'student_id': studentId, 'date': date, 'present': present ? 1 : 0},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
      await batch.commit(noResult: true);
    });
    notifyListeners();
  }

  /// Progress of every active class on [date], keyed by class id.
  Future<Map<int, DaySummary>> daySummaries(String date) async {
    final rows = await _db.rawQuery('''
      SELECT c.id AS class_id,
        (SELECT COUNT(*) FROM students s
           WHERE s.class_id = c.id AND s.archived = 0) AS total,
        (SELECT COUNT(*) FROM attendance a JOIN students s ON s.id = a.student_id
           WHERE s.class_id = c.id AND s.archived = 0 AND a.date = ? AND a.present = 1) AS present,
        (SELECT COUNT(*) FROM attendance a JOIN students s ON s.id = a.student_id
           WHERE s.class_id = c.id AND s.archived = 0 AND a.date = ? AND a.present = 0) AS absent
      FROM classes c WHERE c.archived = 0''', [date, date]);
    return {
      for (final r in rows)
        r['class_id'] as int: DaySummary(
          total: r['total'] as int,
          present: r['present'] as int,
          absent: r['absent'] as int,
        ),
    };
  }

  /// Data for the Excel export of one class between [from] and [to]
  /// (inclusive day keys). Includes every active student, plus archived
  /// students who have at least one mark in the range.
  Future<ClassReport> report(int classId, String from, String to) =>
      _db.transaction((txn) => _report(txn, classId, from, to));

  /// All reports read in one transaction: one consistent snapshot.
  Future<List<ClassReport>> reports(
          List<int> classIds, String from, String to) =>
      _db.transaction((txn) async => [
            for (final id in classIds) await _report(txn, id, from, to),
          ]);

  static Future<ClassReport> _report(
      DatabaseExecutor db, int classId, String from, String to) async {
    final clsRows =
        await db.query('classes', where: 'id = ?', whereArgs: [classId]);
    final cls = clsRows.isEmpty ? null : _classFromRow(clsRows.first);
    final studentRows = await db.rawQuery('''
      SELECT * FROM students
      WHERE class_id = ?
        AND (archived = 0 OR id IN (
          SELECT student_id FROM attendance WHERE date BETWEEN ? AND ?))
      ORDER BY $_orderStudents''', [classId, from, to]);
    final markRows = await db.rawQuery('''
      SELECT a.student_id, a.date, a.present FROM attendance a
      JOIN students s ON s.id = a.student_id
      WHERE s.class_id = ? AND a.date BETWEEN ? AND ?''', [classId, from, to]);
    final marks = <int, Map<String, bool>>{};
    final dates = <String>{};
    for (final r in markRows) {
      final date = r['date'] as String;
      dates.add(date);
      (marks[r['student_id'] as int] ??= {})[date] = (r['present'] as int) == 1;
    }
    return ClassReport(
      className: cls?.name ?? 'Class',
      students: studentRows.map(_studentFromRow).toList(),
      dates: dates.toList()..sort(),
      marks: marks,
    );
  }

  // ------------------------------------------------------------------- meta

  Future<String?> getMeta(String key) async {
    final r = await _db.query('meta', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  /// Meta writes do NOT notify listeners: they are app settings, not
  /// attendance data, and must not trigger another automatic backup.
  Future<void> setMeta(String key, String? value) async {
    if (value == null) {
      await _db.delete('meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await _db.insert('meta', {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  // --------------------------------------------------------- backup/restore

  /// Every class, student and mark, as plain JSON-ready maps.
  /// Read in one transaction, so it is a consistent snapshot even if a
  /// save happens at the same moment.
  Future<Map<String, Object?>> dump() => _db.transaction((txn) async => {
        'classes': await txn.query('classes', orderBy: 'id'),
        'students': await txn.query('students', orderBy: 'id'),
        'attendance':
            await txn.query('attendance', orderBy: 'date, student_id'),
      });

  /// Whether there is any data at all (cheap: stops at the first row).
  Future<bool> hasAnyData() => _hasAnyData(_db);

  static Future<bool> _hasAnyData(DatabaseExecutor db) async {
    final r = await db.rawQuery('SELECT '
        'EXISTS(SELECT 1 FROM classes) OR EXISTS(SELECT 1 FROM students) '
        'OR EXISTS(SELECT 1 FROM attendance) AS any_data');
    return (r.first['any_data'] as int) == 1;
  }

  /// Replaces ALL data with [data] (as produced by [dump]) in one
  /// transaction: if anything is invalid, nothing changes.
  /// With [onlyIfEmpty], the check that there are no classes, students or
  /// marks happens inside the same transaction, nothing is deleted, and it
  /// returns false (changing nothing) if any data exists.
  Future<bool> replaceAll(Map<String, Object?> data,
      {bool onlyIfEmpty = false}) async {
    final classes = _rows(data, 'classes');
    final students = _rows(data, 'students');
    final attendance = _rows(data, 'attendance');
    // Same rules as when adding data in the app, checked up front so the
    // user gets a clear reason (the database would reject some on its own).
    if (classes.isEmpty) {
      throw const FormatException('It has no classes.');
    }
    final currentNames = <String>{};
    for (final c in classes) {
      final name = c['name'];
      if (name is! String ||
          _clean(name).isEmpty ||
          _clean(name).runes.length > maxClassName) {
        throw const FormatException('It has invalid class names.');
      }
      if (!_isFlag(c['archived'])) {
        throw const FormatException('It has invalid data.');
      }
      if ((c['archived'] ?? 0) == 0 &&
          !currentNames.add(_clean(name).toLowerCase())) {
        throw const FormatException('It has two classes with the same name.');
      }
    }
    for (final st in students) {
      if (!_isFlag(st['archived'])) {
        throw const FormatException('It has invalid data.');
      }
      final roll = st['roll'];
      if (roll is! int || roll < 1 || roll > maxRollNumber) {
        throw const FormatException('It has missing or invalid roll numbers.');
      }
      final name = st['name'];
      if (name is! String || nameProblem(name) != null) {
        throw const FormatException('It has invalid student names.');
      }
    }
    final done = await _db.transaction((txn) async {
      if (onlyIfEmpty) {
        if (await _hasAnyData(txn)) return false;
      }
      await txn.delete('attendance');
      await txn.delete('students');
      await txn.delete('classes');
      final batch = txn.batch();
      for (final c in classes) {
        batch.insert('classes', {
          'id': c['id'] as int,
          'name': _clean(c['name'] as String), // same tidying as the app
          'archived': (c['archived'] as int?) ?? 0,
        });
      }
      for (final s in students) {
        batch.insert('students', {
          'id': s['id'] as int,
          'class_id': s['class_id'] as int,
          'name': _clean(s['name'] as String),
          'roll': s['roll'] as int,
          'archived': (s['archived'] as int?) ?? 0,
        });
      }
      for (final a in attendance) {
        final date = a['date'] as String;
        if (!_isRealDay(date)) {
          throw const FormatException('It has invalid dates.');
        }
        final present = a['present'] as int;
        if (present != 0 && present != 1) {
          throw const FormatException('It has invalid data.');
        }
        batch.insert('attendance', {
          'student_id': a['student_id'] as int,
          'date': date,
          'present': present,
        });
      }
      // Foreign keys are enforced, so dangling references throw here and
      // roll back the whole transaction.
      await batch.commit(noResult: true);
      // Unique roll numbers among current students (throwing rolls back).
      final dup = await txn.rawQuery(
          'SELECT 1 FROM students WHERE archived = 0 '
          'GROUP BY class_id, roll HAVING COUNT(*) > 1 LIMIT 1');
      if (dup.isNotEmpty) {
        throw const FormatException(
            'It has the same roll number twice in a class.');
      }
      return true;
    });
    if (done) notifyListeners();
    return done;
  }

  /// `archived` must be 0 or 1 (missing means 0).
  static bool _isFlag(Object? v) => v == null || (v is int && (v == 0 || v == 1));

  /// A real calendar day in `yyyy-MM-dd` form (e.g. not 2026-02-31).
  static bool _isRealDay(String key) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(key)) return false;
    try {
      return dayKey(parseDayKey(key)) == key;
    } catch (_) {
      return false;
    }
  }

  static List<Map<String, Object?>> _rows(Map<String, Object?> data, String k) {
    final v = data[k];
    if (v is! List) throw const FormatException('It has invalid data.');
    return v.map((e) {
      if (e is! Map) throw const FormatException('It has invalid data.');
      return e.cast<String, Object?>();
    }).toList();
  }

  // ---------------------------------------------------------------- helpers

  static String _clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

  static SchoolClass _classFromRow(Map<String, Object?> r) => SchoolClass(
        id: r['id'] as int,
        name: r['name'] as String,
        archived: (r['archived'] as int) == 1,
      );

  static Student _studentFromRow(Map<String, Object?> r) => Student(
        id: r['id'] as int,
        classId: r['class_id'] as int,
        name: r['name'] as String,
        roll: r['roll'] as int,
        archived: (r['archived'] as int) == 1,
      );
}

/// Everything the Excel export needs for one class.
class ClassReport {
  const ClassReport({
    required this.className,
    required this.students,
    required this.dates,
    required this.marks,
  });

  final String className;
  final List<Student> students;

  /// Days (sorted day keys) on which attendance was taken in the range.
  final List<String> dates;

  /// studentId -> (day key -> present?)
  final Map<int, Map<String, bool>> marks;
}
