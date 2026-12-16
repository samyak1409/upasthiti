import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/services/excel_export.dart';

import 'helpers.dart';

String? cell(Sheet s, int col, int row) {
  final v = s.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row)).value;
  return switch (v) {
    null => null,
    TextCellValue() => v.value.text,
    IntCellValue() => v.value.toString(),
    DoubleCellValue() => v.value.toString(),
    _ => v.toString(),
  };
}

void main() {
  test('register grid with totals, one sheet per class', () async {
    final repo = await openTestRepo();
    final c1 = await repo.addClass('11-A Maths');
    final c2 = await repo.addClass('11/A Maths'); // same sheet name once made safe
    final a = await repo.addStudent(c1, 'Aarav', roll: 1);
    final b = await repo.addStudent(c1, 'Bela', roll: 2);
    final gone = await repo.addStudent(c1, 'Chetan', roll: 3);
    await repo.setMarks('2026-12-01', {a: true, b: false, gone: true});
    await repo.setMarks('2026-12-02', {a: true, b: true});
    await repo.setStudentArchived(gone, true);

    final from = DateTime(2026, 12, 1), to = DateTime(2026, 12, 31);
    final bytes = buildWorkbook([
      await repo.report(c1, '2026-12-01', '2026-12-31'),
      await repo.report(c2, '2026-12-01', '2026-12-31'),
    ], from, to);

    final x = Excel.decodeBytes(bytes);
    expect(x.tables.keys.toList(), ['11-A Maths', '11-A Maths (2)']);
    final s = x.tables['11-A Maths']!;
    expect(cell(s, 0, 0), '11-A Maths — 1 Dec 2026 to 31 Dec 2026');
    // Header
    expect([for (var c = 0; c < 8; c++) cell(s, c, 2)],
        ['Roll', 'Name', '1 Dec', '2 Dec', 'Present', 'Absent', 'Days', '%']);
    // Aarav: P P
    expect([for (var c = 0; c < 8; c++) cell(s, c, 3)],
        ['1', 'Aarav', 'P', 'P', '2', '0', '2', '100']);
    // Bela: A P
    expect([for (var c = 0; c < 8; c++) cell(s, c, 4)],
        ['2', 'Bela', 'A', 'P', '1', '1', '2', '50']);
    // Chetan left after day 1: P, blank
    expect([for (var c = 0; c < 8; c++) cell(s, c, 5)],
        ['3', 'Chetan (left)', 'P', null, '1', '0', '1', '100']);
    // Footer: present per day
    expect([cell(s, 1, 6), cell(s, 2, 6), cell(s, 3, 6)], ['Present', '2', '2']);

    final empty = x.tables['11-A Maths (2)']!;
    expect(cell(empty, 1, 4), 'No attendance was taken in this period.');
    await repo.close();
  });

  test('sheet names are sanitised and limited to 31 chars', () async {
    final repo = await openTestRepo();
    final c = await repo.addClass('Class 12/B [Maths]: a very long name indeed');
    final bytes = buildWorkbook(
        [await repo.report(c, '2026-12-01', '2026-12-31')],
        DateTime(2026, 12, 1), DateTime(2026, 12, 31));
    final name = Excel.decodeBytes(bytes).tables.keys.single;
    expect(name.length, lessThanOrEqualTo(31));
    expect(name, isNot(matches(RegExp(r'[\[\]:*?/\\]'))));
    await repo.close();
  });

  test('headers include the year when the period crosses a year', () async {
    final repo = await openTestRepo();
    final c = await repo.addClass('Sheet1');
    final a = await repo.addStudent(c, 'A');
    await repo.setMark(a, '2026-12-31', true);
    await repo.setMark(a, '2027-01-01', false);
    final bytes = buildWorkbook(
        [await repo.report(c, '2026-04-01', '2027-03-31')],
        DateTime(2026, 4, 1), DateTime(2027, 3, 31));
    final x = Excel.decodeBytes(bytes);
    final s = x.tables['Sheet1']!;
    expect([cell(s, 2, 2), cell(s, 3, 2)], ["31 Dec '26", "1 Jan '27"]);
    await repo.close();
  });

  test('file name', () {
    expect(exportFileName(DateTime(2026, 12, 1), DateTime(2026, 12, 16)),
        'Attendance 2026-12-01 to 2026-12-16.xlsx');
  });
}
