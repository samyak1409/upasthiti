import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/data/student_list_parser.dart';

import 'helpers.dart';

void main() {
  test('one name per line, in order; blank lines skipped, spaces tidied', () {
    expect(parseStudentNames('Aarav Sharma\r\n\n  Diya   Patel  \n'),
        ['Aarav Sharma', 'Diya Patel']);
  });

  test('a name may not start with a digit; nothing is changed silently', () {
    expect(nameProblem('Aarav'), isNull);
    expect(nameProblem('Aarav 2'), isNull);
    expect(nameProblem('1. Aarav'), "A name can't start with a number.");
    expect(nameProblem('3D Kumar'), "A name can't start with a number.");
    expect(nameProblem('  '), 'Name is required.');

    final names = parseStudentNames('Aarav\n2. Diya\nKabir\n4 Meera');
    expect(names, ['Aarav', '2. Diya', 'Kabir', '4 Meera']); // kept as typed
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
