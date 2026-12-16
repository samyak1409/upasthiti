import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';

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
      'roll IS NULL, roll, name COLLATE NOCASE, id';

  /// Opens (creating if needed) the database at [path].
  /// Pass [factory] in tests (sqflite_common_ffi); the app uses the default.
  static Future<Repository> open(String path, {DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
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
        roll INTEGER,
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

  Future<int> addClass(String name) async {
    final id = await _db.insert('classes', {'name': _clean(name)});
    notifyListeners();
    return id;
  }

  Future<void> renameClass(int id, String name) async {
    await _db.update('classes', {'name': _clean(name)},
        where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  Future<void> setClassArchived(int id, bool archived) async {
    await _db.update('classes', {'archived': archived ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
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

  Future<int> addStudent(int classId, String name, {int? roll}) async {
    final id = await _db.insert('students', {
      'class_id': classId,
      'name': _clean(name),
      'roll': roll,
    });
    notifyListeners();
    return id;
  }

  /// Adds many students in one transaction (all or nothing).
  Future<void> addStudents(
      int classId, List<({String name, int? roll})> list) async {
    if (list.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final s in list) {
        batch.insert('students', {
          'class_id': classId,
          'name': _clean(s.name),
          'roll': s.roll,
        });
      }
      await batch.commit(noResult: true);
    });
    notifyListeners();
  }

  Future<void> updateStudent(int id, {required String name, int? roll}) async {
    await _db.update('students', {'name': _clean(name), 'roll': roll},
        where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  /// Archiving hides a student from daily marking but keeps their history.
  Future<void> setStudentArchived(int id, bool archived) async {
    await _db.update('students', {'archived': archived ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  /// Permanently deletes a student and all their attendance.
  Future<void> deleteStudent(int id) async {
    await _db.delete('students', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  /// Highest roll number in the class (active or archived), or 0.
  Future<int> maxRoll(int classId) async {
    final r = await _db.rawQuery(
        'SELECT MAX(roll) AS m FROM students WHERE class_id = ?', [classId]);
    return (r.first['m'] as int?) ?? 0;
  }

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
  Future<ClassReport> report(int classId, String from, String to) async {
    final cls = await classById(classId);
    final studentRows = await _db.rawQuery('''
      SELECT * FROM students
      WHERE class_id = ?
        AND (archived = 0 OR id IN (
          SELECT student_id FROM attendance WHERE date BETWEEN ? AND ?))
      ORDER BY $_orderStudents''', [classId, from, to]);
    final markRows = await _db.rawQuery('''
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
  Future<Map<String, Object?>> dump() async {
    return {
      'classes': await _db.query('classes', orderBy: 'id'),
      'students': await _db.query('students', orderBy: 'id'),
      'attendance': await _db.query('attendance', orderBy: 'date, student_id'),
    };
  }

  /// Replaces ALL data with [data] (as produced by [dump]) in one
  /// transaction: if anything is invalid, nothing changes.
  Future<void> replaceAll(Map<String, Object?> data) async {
    final classes = _rows(data, 'classes');
    final students = _rows(data, 'students');
    final attendance = _rows(data, 'attendance');
    await _db.transaction((txn) async {
      await txn.delete('attendance');
      await txn.delete('students');
      await txn.delete('classes');
      final batch = txn.batch();
      for (final c in classes) {
        batch.insert('classes', {
          'id': c['id'] as int,
          'name': c['name'] as String,
          'archived': (c['archived'] as int?) ?? 0,
        });
      }
      for (final s in students) {
        batch.insert('students', {
          'id': s['id'] as int,
          'class_id': s['class_id'] as int,
          'name': s['name'] as String,
          'roll': s['roll'] as int?,
          'archived': (s['archived'] as int?) ?? 0,
        });
      }
      for (final a in attendance) {
        final date = a['date'] as String;
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
          throw FormatException('Bad date in backup: $date');
        }
        final present = a['present'] as int;
        if (present != 0 && present != 1) {
          throw FormatException('Bad mark in backup: $present');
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
    });
    notifyListeners();
  }

  static List<Map<String, Object?>> _rows(Map<String, Object?> data, String k) {
    final v = data[k];
    if (v is! List) throw FormatException('Backup is missing "$k".');
    return v.map((e) {
      if (e is! Map) throw FormatException('Backup has a bad "$k" entry.');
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
        roll: r['roll'] as int?,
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
