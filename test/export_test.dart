import 'dart:convert';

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

  test('file name: readable, always coded, never colliding, bounded', () {
    final from = DateTime(2026, 12, 1), to = DateTime(2026, 12, 16);
    ({int id, String name, bool archived}) c(int id, String name,
            [bool archived = false]) =>
        (id: id, name: name, archived: archived);
    String f(List<({int id, String name, bool archived})> cs) =>
        exportFileName(from, to, cs);

    expect(f([c(4, '11-A Maths')]),
        'Attendance 11-A Maths 2026-12-01 to 2026-12-16 #4.xlsx');
    expect(f([c(7, '12-B Maths'), c(2, '11-A Maths')]),
        'Attendance 12-B Maths, 11-A Maths 2026-12-01 to 2026-12-16 #2-7.xlsx');
    expect(f([c(4, '11-A Maths', true)]),
        'Attendance 11-A Maths (archived) 2026-12-01 to 2026-12-16 #4.xlsx');
    expect(f([c(3, '12/B Maths #3')]),
        'Attendance 12-B Maths -3 2026-12-01 to 2026-12-16 #3.xlsx');

    // Pairs that could collide before are different now.
    final pairs = [
      ([c(3, '12/B Maths')], [c(8, '12-B Maths #3')]),
      ([c(4, 'X', true)], [c(9, 'X')]), // archived vs new class, same name
      ([c(5, 'A, B')], [c(1, 'A'), c(2, 'B')]),
    ];
    for (final (a, b) in pairs) {
      expect(f(a), isNot(f(b)));
    }
    // Same selection, same name (re-export replaces the older copy); the
    // code doesn't depend on order.
    expect(f([c(2, 'A'), c(1, 'B')]), f([c(2, 'A'), c(1, 'B')]));
    expect(selectionCode([2, 1]), selectionCode([1, 2]));

    // Long selections: fixed-length hash, and the name stays bounded in
    // bytes even with many classes and non-Latin names.
    final many = [for (var i = 1; i <= 40; i++) c(i, 'कक्षा $i गणित विज्ञान')];
    final name = f(many);
    expect(name, contains(' #h'));
    expect(utf8.encode(name).length, lessThan(200));
    expect(selectionCode([for (var i = 1; i <= 40; i++) i]), hasLength(33));
    // The pair GPT found colliding under the old 32-bit hash now differs.
    expect(selectionCode([1, 2, 3, 12, 14, 19, 20, 22, 30, 31, 32, 33, 34]),
        isNot(selectionCode([1, 2, 4, 6, 13, 18, 27, 30, 31, 32, 33, 34, 35])));
    expect(selectionCode([1, 2, 3, 12, 14, 19, 20, 22]), '1-2-3-12-14-19-20-22');
    expect(selectionCode([1, 2, 4, 6, 13, 18, 27, 30]), '1-2-4-6-13-18-27-30');
    // Long selections really go through SHA-256, and different ones differ.
    final longA = [for (var i = 1; i <= 20; i++) i];
    final longB = [...longA.take(19), 21];
    expect(([...longA]..sort()).join('-').length, greaterThan(40));
    expect(selectionCode(longA), startsWith('h'));
    expect(selectionCode(longB), startsWith('h'));
    expect(selectionCode(longA), isNot(selectionCode(longB)));
    expect(selectionCode([3, 1, 2]), '1-2-3');
    expect(selectionCode([for (var i = 40; i >= 1; i--) i]),
        selectionCode([for (var i = 1; i <= 40; i++) i]));
    final huge = f([c(1, 'क' * 200)]);
    expect(utf8.encode(huge).length, lessThan(200));
    expect(huge, startsWith('Attendance कककक')); // shortened, not "1 classes"
  });

  test('reports() reads all classes in one go', () async {
    final repo = await openTestRepo();
    final a = await repo.addClass('A');
    final b = await repo.addClass('B');
    final s = await repo.addStudent(a, 'S');
    await repo.setMark(s, '2026-12-01', true);
    final r = await repo.reports([a, b], '2026-12-01', '2026-12-31');
    expect(r.map((x) => x.className), ['A', 'B']);
    expect(r.first.dates, ['2026-12-01']);
    await repo.close();
  });
}
