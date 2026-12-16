import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/student_list_parser.dart';

void main() {
  test('names only get sequential rolls after current max', () {
    final r = parseStudentList('Aarav Sharma\n\n  Diya   Patel  \n', currentMaxRoll: 5);
    expect(r, [(name: 'Aarav Sharma', roll: 6), (name: 'Diya Patel', roll: 7)]);
  });

  test('explicit roll formats', () {
    final r = parseStudentList(
        '1 Aarav\n2. Diya\n3) Kabir\n4 - Meera\n5, Rohan\n6\tSara\n7:Tanvi');
    expect(r.map((e) => e.roll), [1, 2, 3, 4, 5, 6, 7]);
    expect(r.map((e) => e.name),
        ['Aarav', 'Diya', 'Kabir', 'Meera', 'Rohan', 'Sara', 'Tanvi']);
  });

  test('mixed: auto roll continues after highest explicit roll', () {
    final r = parseStudentList('10 A\nB\nC', currentMaxRoll: 2);
    expect(r.map((e) => e.roll), [10, 11, 12]);
  });

  test('number-only lines are skipped; windows newlines ok', () {
    final r = parseStudentList('12\r\n13.\r\nRiya\r\n');
    expect(r, [(name: 'Riya', roll: 1)]);
  });
}
