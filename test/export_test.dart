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
  Future<(List<int>, int, int)> sampleBook(ExcelOptions o) async {
    final repo = await openTestRepo();
    final c1 = await repo.addClass('11-A Maths');
    final c2 = await repo.addClass('11/A Maths'); // same sheet name once made safe
    final a = await repo.addStudent(c1, 'Aditi', roll: 1);
    final b = await repo.addStudent(c1, 'Bela', roll: 2);
    final gone = await repo.addStudent(c1, 'Charu', roll: 3);
    await repo.setMarks('2026-12-01', {a: true, b: false, gone: true});
    await repo.setMarks('2026-12-02', {a: true, b: true});
    await repo.setMarks('2026-12-03', {a: true, b: false});
    await repo.setStudentArchived(gone, true);
    final bytes = buildWorkbook(
        await repo.reports([c1, c2], '2026-12-01', '2026-12-31'),
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 31),
        options: o);
    await repo.close();
    return (bytes, c1, c2);
  }

  test('default (all options on): summary, weekdays, totals, red, % format',
      () async {
    final (bytes, _, _) = await sampleBook(const ExcelOptions());
    final x = Excel.decodeBytes(bytes);
    expect(x.tables.keys.toList(), ['Summary', '11-A Maths', '11-A Maths (2)']);

    final s = x.tables['11-A Maths']!;
    expect(cell(s, 0, 0), '11-A Maths — 1 Dec 2026 to 31 Dec 2026');
    expect(cell(s, 0, 1), 'P = Present, A = Absent · Red: below 75%');
    expect([for (var c = 0; c < 9; c++) cell(s, c, 2)],
        ['Roll', 'Name', '1 Dec', '2 Dec', '3 Dec', 'Present', 'Absent', 'Days', '%']);
    expect([cell(s, 2, 3), cell(s, 3, 3), cell(s, 4, 3)], ['Tue', 'Wed', 'Thu']);
    // Aditi: P P P = 100%; Bela: A P A = 33.3% (low); Charu left: P = 100%
    expect([for (var c = 0; c < 9; c++) cell(s, c, 4)],
        ['1', 'Aditi', 'P', 'P', 'P', '3', '0', '3', '1']); // 100%
    expect([for (var c = 0; c < 9; c++) cell(s, c, 5)],
        ['2', 'Bela', 'A', 'P', 'A', '1', '2', '3', '0.333']);
    expect([for (var c = 0; c < 9; c++) cell(s, c, 6)],
        ['3', 'Charu (left)', 'P', null, null, '1', '0', '1', '1']);
    // % shown as a percentage, low attendance in red.
    CellStyle? style(int col, int row) => s
        .cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row))
        .cellStyle;
    expect(style(8, 4)!.numberFormat.formatCode, '0.0%');
    expect(style(1, 5)!.fontColor.colorHex, 'FFC62828'); // Bela's name
    expect(style(8, 5)!.fontColor.colorHex, 'FFC62828'); // Bela's %
    expect(style(1, 4)!.fontColor.colorHex, isNot('FFC62828')); // Aditi
    // Daily totals.
    expect([for (var c = 1; c < 5; c++) cell(s, c, 7)], ['Present', '2', '2', '1']);
    expect([for (var c = 1; c < 5; c++) cell(s, c, 8)], ['Absent', '1', '0', '1']);
    expect([for (var c = 1; c < 5; c++) cell(s, c, 9)],
        ['% present', '0.667', '1', '0.5']);

    // Summary: students, days, average %, below 75%.
    final sum = x.tables['Summary']!;
    expect([for (var c = 0; c < 5; c++) cell(sum, c, 2)],
        ['Class', 'Students', 'Days taken', 'Overall %', 'Below 75%']);
    expect([for (var c = 0; c < 5; c++) cell(sum, c, 3)],
        ['11-A Maths', '3', '3', '0.714', '1']);
    expect([for (var c = 0; c < 5; c++) cell(sum, c, 4)],
        ['11/A Maths', '0', '0', null, '0']);

    final empty = x.tables['11-A Maths (2)']!;
    expect(cell(empty, 1, 5), 'No attendance was taken in this period.');
  });

  test('all options off: plain grid as before', () async {
    final (bytes, _, _) = await sampleBook(const ExcelOptions(
        lowInRed: false,
        dailyTotals: false,
        clearerGrid: false,
        summarySheet: false));
    final x = Excel.decodeBytes(bytes);
    expect(x.tables.keys.toList(), ['11-A Maths', '11-A Maths (2)']);
    final s = x.tables['11-A Maths']!;
    expect(cell(s, 0, 1), isNull); // no legend
    expect([for (var c = 0; c < 9; c++) cell(s, c, 3)],
        ['1', 'Aditi', 'P', 'P', 'P', '3', '0', '3', '100']);
    expect([for (var c = 0; c < 9; c++) cell(s, c, 4)],
        ['2', 'Bela', 'A', 'P', 'A', '1', '2', '3', '33.3']);
    final nameStyle = s
        .cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 4))
        .cellStyle;
    expect(nameStyle?.fontColor.colorHex, isNot('FFC62828')); // not red
    expect(cell(s, 1, 6), isNull); // no totals rows (Charu is row 5)
  });

  test('summary sheet only when several classes are exported', () async {
    final repo = await openTestRepo();
    final c = await repo.addClass('Only');
    final bytes = buildWorkbook(
        await repo.reports([c], '2026-12-01', '2026-12-31'),
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 31));
    expect(Excel.decodeBytes(bytes).tables.keys.toList(), ['Only']);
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
