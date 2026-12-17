import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/repository.dart';

import 'helpers.dart';

void main() {
  late Repository repo;

  setUp(() async => repo = await openTestRepo());
  tearDown(() => repo.close());

  test('classes: add, rename, archive, restore, sorted by name', () async {
    final b = await repo.addClass('  12-B   Maths ');
    final a = await repo.addClass('11-A Maths');
    expect((await repo.classes()).map((c) => c.name), ['11-A Maths', '12-B Maths']);

    await repo.renameClass(a, '11-C Maths');
    await repo.setClassArchived(b, true);
    expect((await repo.classes()).map((c) => c.name), ['11-C Maths']);
    expect((await repo.classes(archived: true)).single.id, b);

    await repo.setClassArchived(b, false);
    expect(await repo.classes(), hasLength(2));
  });

  test('students sorted by roll', () async {
    final c = await repo.addClass('X');
    await repo.addStudent(c, 'Zoya', roll: 2);
    await repo.addStudent(c, 'Bob', roll: 1);
    await repo.addStudent(c, 'Cat', roll: 10);
    await repo.addStudent(c, 'Amy'); // next number: 11
    expect((await repo.students(c)).map((s) => s.name), ['Bob', 'Zoya', 'Cat', 'Amy']);
    expect(await repo.maxRoll(c), 11);
  });

  test('marks: set, overwrite, clear, bulk, per-day isolation', () async {
    final c = await repo.addClass('X');
    final s1 = await repo.addStudent(c, 'A', roll: 1);
    final s2 = await repo.addStudent(c, 'B', roll: 2);

    await repo.setMark(s1, '2026-12-16', true);
    await repo.setMark(s1, '2026-12-16', false);
    expect(await repo.marks(c, '2026-12-16'), {s1: false});

    await repo.setMarks('2026-12-16', {s1: true, s2: true});
    expect(await repo.marks(c, '2026-12-16'), {s1: true, s2: true});
    expect(await repo.marks(c, '2026-12-15'), isEmpty);

    await repo.setMarks('2026-12-16', {s1: null, s2: false});
    expect(await repo.marks(c, '2026-12-16'), {s2: false});

    await repo.setMark(s2, '2026-12-16', null);
    expect(await repo.marks(c, '2026-12-16'), isEmpty);
  });

  test('marks of one class never leak into another', () async {
    final c1 = await repo.addClass('One');
    final c2 = await repo.addClass('Two');
    final a = await repo.addStudent(c1, 'A');
    final b = await repo.addStudent(c2, 'B');
    await repo.setMarks('2026-12-16', {a: true, b: false});
    expect(await repo.marks(c1, '2026-12-16'), {a: true});
    expect(await repo.marks(c2, '2026-12-16'), {b: false});
  });

  test('archived student keeps history and shows only on days they were marked',
      () async {
    final c = await repo.addClass('X');
    final s1 = await repo.addStudent(c, 'A stays');
    final s2 = await repo.addStudent(c, 'B leaves');
    await repo.setMarks('2026-12-01', {s1: true, s2: true});
    await repo.setStudentArchived(s2, true);

    expect((await repo.studentsForDay(c, '2026-12-01')).map((s) => s.id), [s1, s2]);
    expect((await repo.studentsForDay(c, '2026-12-02')).map((s) => s.id), [s1]);
    expect(await repo.marks(c, '2026-12-01'), {s1: true, s2: true});

    final r = await repo.report(c, '2026-12-01', '2026-12-31');
    expect(r.students.map((s) => s.id), [s1, s2]);
    final later = await repo.report(c, '2026-12-02', '2026-12-31');
    expect(later.students.map((s) => s.id), [s1]);
  });

  test('day summaries count only active students', () async {
    final c = await repo.addClass('X');
    final empty = await repo.addClass('Empty');
    final a = await repo.addStudent(c, 'A');
    final b = await repo.addStudent(c, 'B');
    final gone = await repo.addStudent(c, 'C');
    await repo.setMarks('2026-12-16', {a: true, gone: false});
    await repo.setStudentArchived(gone, true);

    final s = (await repo.daySummaries('2026-12-16'))[c]!;
    expect((s.total, s.present, s.absent, s.complete), (2, 1, 0, false));
    await repo.setMark(b, '2026-12-16', false);
    final s2 = (await repo.daySummaries('2026-12-16'))[c]!;
    expect((s2.marked, s2.complete), (2, true));
    expect((await repo.daySummaries('2026-12-16'))[empty]!.total, 0);
  });

  test('report: only days with attendance, sorted, inclusive range', () async {
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-03', true);
    await repo.setMark(a, '2026-12-01', false);
    await repo.setMark(a, '2026-11-30', true);
    await repo.setMark(a, '2026-12-31', true);
    final r = await repo.report(c, '2026-12-01', '2026-12-31');
    expect(r.dates, ['2026-12-01', '2026-12-03', '2026-12-31']);
    expect(r.marks[a], {'2026-12-01': false, '2026-12-03': true, '2026-12-31': true});
  });

  test('deleting a class or student removes their attendance', () async {
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A');
    final b = await repo.addStudent(c, 'B');
    await repo.setMarks('2026-12-16', {a: true, b: true});
    await repo.deleteStudent(a);
    expect(await repo.marks(c, '2026-12-16'), {b: true});
    await repo.deleteClass(c);
    final dump = await repo.dump();
    expect(dump['students'], isEmpty);
    expect(dump['attendance'], isEmpty);
  });

  test('dump/replaceAll round trip, and bad data changes nothing', () async {
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A', roll: 1);
    await repo.setMark(a, '2026-12-16', true);
    final dump = await repo.dump();

    await repo.addClass('Extra');
    await repo.replaceAll(dump);
    expect((await repo.classes()).map((c) => c.name), ['X']);
    expect(await repo.marks(c, '2026-12-16'), {a: true});

    // Dangling student reference: must fail and leave data untouched.
    final bad = {
      ...dump,
      'attendance': [
        {'student_id': 999, 'date': '2026-12-16', 'present': 1},
      ],
    };
    await expectLater(repo.replaceAll(bad), throwsA(anything));
    expect(await repo.marks(c, '2026-12-16'), {a: true});

    await expectLater(repo.replaceAll({'classes': []}), throwsFormatException);
    expect(await repo.classes(), hasLength(1));
  });

  test('every mutation notifies listeners; meta writes do not', () async {
    var n = 0;
    repo.addListener(() => n++);
    final c = await repo.addClass('X');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-16', true);
    expect(n, 3);
    await repo.setMeta('k', 'v');
    expect(await repo.getMeta('k'), 'v');
    expect(n, 3);
  });

  test('class names: unique among current classes, ignoring case', () async {
    final a = await repo.addClass('11-A Maths');
    await expectLater(repo.addClass('11-a maths'), throwsFormatException);
    await expectLater(repo.addClass('  '), throwsFormatException);
    await repo.deleteClass(await repo.addClass('a' * 20)); // longest allowed
    await expectLater(repo.addClass('b' * 21), throwsFormatException);
    final b = await repo.addClass('12-B Maths');
    await expectLater(repo.renameClass(b, '11-A MATHS'), throwsFormatException);
    await repo.renameClass(a, '11-A Maths'); // own name is fine

    // An archived class doesn't block the name; restoring it then does.
    await repo.setClassArchived(a, true);
    final c = await repo.addClass('11-A Maths');
    await expectLater(repo.setClassArchived(a, false), throwsFormatException);
    // Restored under a new name instead (which must be free too).
    await expectLater(repo.setClassArchived(a, false, newName: '12-b maths'),
        throwsFormatException);
    await repo.setClassArchived(a, false, newName: '11-A Maths 2025');
    expect(await repo.classNamesInUse(),
        {'11-a maths', '12-b maths', '11-a maths 2025'});
    expect(c, isNot(a));
  });

  test('hasAnyData is false only for a completely empty database', () async {
    expect(await repo.hasAnyData(), isFalse);
    await repo.addClass('X');
    expect(await repo.hasAnyData(), isTrue);
  });
}
