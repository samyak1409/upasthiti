import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/data/roll_rules.dart';

import 'helpers.dart';

void main() {
  group('rollProblem(s)', () {
    test('required, 1–999, not taken', () {
      expect(rollProblem(null, {}), 'Roll no. is required.');
      expect(rollProblem(0, {}), 'Roll no. must be 1–999.');
      expect(rollProblem(1000, {}), 'Roll no. must be 1–999.');
      expect(rollProblem(1, {}), isNull);
      expect(rollProblem(999, {}), isNull);
      expect(rollProblem(3, {3: 'Diya'}), 'Roll 3 is taken by Diya.');
    });

    test('used twice in one batch', () {
      expect(rollProblems([5, 5], {}), ['Roll 5 is used twice.']);
      expect(rollProblems([1, 2], {}), isEmpty);
    });
  });

  group('repository enforces roll rules', () {
    late Repository repo;
    late int c;
    setUp(() async {
      repo = await openTestRepo();
      c = await repo.addClass('X');
    });
    tearDown(() => repo.close());

    test('names get the next roll numbers, in order', () async {
      await repo.addStudents(c, ['A', 'B']);
      await repo.addStudents(c, ['C']);
      expect((await repo.students(c)).map((s) => (s.name, s.roll)),
          [('A', 1), ('B', 2), ('C', 3)]);
    });

    test('numbering continues after a removed student (no silent reuse)',
        () async {
      final a = await repo.addStudent(c, 'A');
      await repo.setStudentArchived(a, true);
      await repo.addStudents(c, ['B']);
      expect((await repo.students(c)).single.roll, 2);
    });

    test('past 999 is rejected, nothing saved', () async {
      await repo.addStudent(c, 'A', roll: 998);
      await expectLater(repo.addStudents(c, ['B', 'C']),
          throwsA(isA<RollNumberException>()));
      expect(await repo.students(c), hasLength(1));
    });

    test('add with a taken or invalid roll is rejected', () async {
      await repo.addStudent(c, 'A', roll: 1);
      await expectLater(repo.addStudent(c, 'B', roll: 1),
          throwsA(isA<RollNumberException>()));
      await expectLater(repo.addStudent(c, 'B', roll: 1000),
          throwsA(isA<RollNumberException>()));
    });

    test('same roll in another class is fine', () async {
      final other = await repo.addClass('Y');
      await repo.addStudent(c, 'A', roll: 1);
      await repo.addStudent(other, 'B', roll: 1);
    });

    test('edit: keeping own roll is fine, taking another is not', () async {
      final a = await repo.addStudent(c, 'A', roll: 1);
      await repo.addStudent(c, 'B', roll: 2);
      await repo.updateStudent(a, name: 'A2', roll: 1);
      await expectLater(repo.updateStudent(a, name: 'A2', roll: 2),
          throwsA(isA<RollNumberException>()));
      await expectLater(repo.updateStudent(a, name: 'A2', roll: 0),
          throwsA(isA<RollNumberException>()));
      expect((await repo.students(c)).first.roll, 1);
    });

    test('removed student frees the roll; restoring it then is blocked',
        () async {
      final a = await repo.addStudent(c, 'A', roll: 1);
      await repo.setStudentArchived(a, true);
      final b = await repo.addStudent(c, 'B', roll: 1); // reuse allowed
      await expectLater(
          repo.setStudentArchived(a, false),
          throwsA(isA<RollNumberException>().having((e) => e.message,
              'message', "Roll 1 is now B's. Change B's roll first.")));
      await repo.updateStudent(b, name: 'B', roll: 2);
      await repo.setStudentArchived(a, false); // now fine
      expect(await repo.students(c), hasLength(2));
    });

    test('rollsInUse lists current students only, minus exceptId', () async {
      final a = await repo.addStudent(c, 'A', roll: 1);
      final b = await repo.addStudent(c, 'B', roll: 2);
      await repo.setStudentArchived(b, true);
      expect(await repo.rollsInUse(c), {1: 'A'});
      expect(await repo.rollsInUse(c, exceptId: a), isEmpty);
    });

    test('restoring data with bad roll numbers is refused, nothing changes',
        () async {
      await repo.addStudent(c, 'Keep', roll: 1);
      final good = await repo.dump();
      Map<String, Object?> withStudents(List<Map<String, Object?>> s) =>
          {...good, 'students': s, 'attendance': []};
      for (final students in [
        [
          {'id': 1, 'class_id': c, 'name': 'A', 'roll': 1, 'archived': 0},
          {'id': 2, 'class_id': c, 'name': 'B', 'roll': 1, 'archived': 0},
        ],
        [
          {'id': 1, 'class_id': c, 'name': 'A', 'roll': 1000, 'archived': 0},
        ],
        [
          {'id': 1, 'class_id': c, 'name': 'A', 'roll': null, 'archived': 0},
        ],
      ]) {
        await expectLater(repo.replaceAll(withStudents(students)),
            throwsA(anything));
        expect((await repo.students(c)).single.name, 'Keep');
      }
      // A removed and a current student may share a number.
      await repo.replaceAll(withStudents([
        {'id': 1, 'class_id': c, 'name': 'A', 'roll': 1, 'archived': 0},
        {'id': 2, 'class_id': c, 'name': 'B', 'roll': 1, 'archived': 1},
      ]));
    });
  });
}
