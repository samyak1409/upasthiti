import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/data/student_list_parser.dart';

import 'helpers.dart';

void main() {
  test('one name per line, in order; blank lines skipped, spaces tidied', () {
    expect(parseStudentNames('Aditi Sharma\r\n\n  Diya   Patel  \n'),
        ['Aditi Sharma', 'Diya Patel']);
  });

  test('a name may not start with a digit; nothing is changed silently', () {
    expect(nameProblem('Aditi'), isNull);
    expect(nameProblem('Aditi 2'), isNull);
    expect(nameProblem('1. Aditi'), "A name can't start with a number.");
    expect(nameProblem('3D Kumar'), "A name can't start with a number.");
    expect(nameProblem('  '), 'Name is required.');
    expect(nameProblem('Aishwarya Rajeshkumar Venkataraman'), isNull); // 34
    expect(nameProblem('a' * 40), isNull);
    expect(nameProblem('a' * 41), 'Name can be at most 40 characters.');
    expect(nameProblem('  ${'a' * 20}    ${'b' * 19}  '), isNull); // spaces tidied
    expect(nameProblems(['Aditi', 'x' * 41, '2 B']), [
      'Line 2 is too long (max 40 characters).',
      'Line 3 starts with a number. Type names only.',
    ]);

    final names = parseStudentNames('Aditi\n2. Diya\nKavya\n4 Meera');
    expect(names, ['Aditi', '2. Diya', 'Kavya', '4 Meera']); // kept as typed
    expect(nameProblems(names), [
      'Line 2 starts with a number. Type names only.',
      'Line 4 starts with a number. Type names only.',
    ]);
  });

  test('the data layer rejects such names too', () async {
    final Repository repo = await openTestRepo();
    final c = await repo.addClass('X');
    await expectLater(repo.addStudents(c, ['Ok', '1 Bad']), throwsFormatException);
    await expectLater(repo.addStudent(c, '1 Bad'), throwsFormatException);
    final a = await repo.addStudent(c, 'Ok');
    await expectLater(
        repo.updateStudent(a, name: '9 Bad', roll: 1), throwsFormatException);
    expect((await repo.students(c)).single.name, 'Ok');
    await repo.close();
  });

  test('addDays is calendar arithmetic across month and year ends', () {
    expect(addDays(DateTime(2026, 3, 1), -1), DateTime(2026, 2, 28));
    expect(addDays(DateTime(2026, 12, 31), 1), DateTime(2027, 1, 1));
    expect(addDays(DateTime(2024, 2, 28), 1), DateTime(2024, 2, 29));
  });
}
