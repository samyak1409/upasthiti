import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/repository.dart';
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
        ['Roll', 'Name', '1 Dec', '2 Dec', '3 Dec', 'Total', 'Present', 'Absent', '%']);
    expect([cell(s, 2, 3), cell(s, 3, 3), cell(s, 4, 3)], ['Tue', 'Wed', 'Thu']);
    // Aditi: P P P = 100%; Bela: A P A = 33.3% (low); Charu left: P = 100%
    expect([for (var c = 0; c < 9; c++) cell(s, c, 4)],
        ['1', 'Aditi', 'P', 'P', 'P', '3', '3', '0', '1']); // 100%
    expect([for (var c = 0; c < 9; c++) cell(s, c, 5)],
        ['2', 'Bela', 'A', 'P', 'A', '3', '1', '2', '0.333']);
    expect([for (var c = 0; c < 9; c++) cell(s, c, 6)],
        ['3', 'Charu (Left)', 'P', null, null, '1', '1', '0', '1']);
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
        ['1', 'Aditi', 'P', 'P', 'P', '3', '3', '0', '100']);
    expect([for (var c = 0; c < 9; c++) cell(s, c, 4)],
        ['2', 'Bela', 'A', 'P', 'A', '3', '1', '2', '33.3']);
    final nameStyle = s
        .cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 4))
        .cellStyle;
    expect(nameStyle?.fontColor.colorHex, isNot('FFC62828')); // not red
    expect(cell(s, 1, 6), isNull); // no totals rows (Charu is row 5)
  });

  test('session start: this year once the month is reached, else last year',
      () {
    expect(sessionStart(DateTime(2026, 12, 18), 7), DateTime(2026, 7, 1));
    expect(sessionStart(DateTime(2026, 7, 1), 7), DateTime(2026, 7, 1));
    expect(sessionStart(DateTime(2026, 6, 30), 7), DateTime(2025, 7, 1));
    expect(sessionStart(DateTime(2026, 3, 5), 4), DateTime(2025, 4, 1));
    expect(sessionStart(DateTime(2026, 3, 5), 1), DateTime(2026, 1, 1));
  });

  test('the low-attendance limit can be changed', () async {
    final (bytes, _, _) =
        await sampleBook(const ExcelOptions(lowPercent: 30));
    final x = Excel.decodeBytes(bytes);
    final s = x.tables['11-A Maths']!;
    expect(cell(s, 0, 1), 'P = Present, A = Absent · Red: below 30%');
    // Bela's 33.3% is no longer low.
    expect(
        s.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 5))
            .cellStyle?.fontColor.colorHex,
        isNot('FFC62828'));
    final sum = x.tables['Summary']!;
    expect(cell(sum, 4, 2), 'Below 30%');
    expect(cell(sum, 4, 3), '0');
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

  test('sheet names are sanitised and within 31 chars', () async {
    final repo = await openTestRepo();
    final c = await repo.addClass('12/B [Maths]: x*?');
    final bytes = buildWorkbook(
        [await repo.report(c, '2026-12-01', '2026-12-31')],
        DateTime(2026, 12, 1), DateTime(2026, 12, 31));
    final name = Excel.decodeBytes(bytes).tables.keys.single;
    expect(name.length, lessThanOrEqualTo(31));
    expect(name, isNot(matches(RegExp(r'[\[\]:*?/\\]'))));
    await repo.close();
  });

  test('long class names are cut to 31 chars, even with a suffix', () {
    const long = 'Class 11 Standard Applied Mathematics'; // 37 chars
    ClassReport r() => const ClassReport(
        className: long, students: [], dates: [], marks: {});
    final bytes = buildWorkbook([r(), r()], DateTime(2026, 12, 1),
        DateTime(2026, 12, 31));
    final names = Excel.decodeBytes(bytes).tables.keys.toList();
    expect(names, [
      'Summary',
      'Class 11 Standard Applied Mathe', // 31
      'Class 11 Standard Applied M (2)', // 31
    ]);
  });

  test('cutting never splits an emoji or ends on an apostrophe', () {
    ClassReport r(String name) => ClassReport(
        className: name, students: const [], dates: const [], marks: const {});
    List<String> sheets(String name) => Excel.decodeBytes(buildWorkbook(
            [r(name)], DateTime(2026, 12, 1), DateTime(2026, 12, 31)))
        .tables
        .keys
        .toList();
    // The emoji's two UTF-16 units sit at positions 30 and 31.
    final emoji = sheets('${'a' * 30}🏆 team').single;
    expect(emoji, 'a' * 30);
    // The 31st character is an apostrophe.
    final quote = sheets("${'b' * 30}' team").single;
    expect(quote, 'b' * 30);
  });

  test('a class named History gets a sheet name Excel accepts', () async {
    final repo = await openTestRepo();
    final c = await repo.addClass('history');
    final bytes = buildWorkbook(
        [await repo.report(c, '2026-12-01', '2026-12-31')],
        DateTime(2026, 12, 1), DateTime(2026, 12, 31));
    expect(Excel.decodeBytes(bytes).tables.keys.single, 'History class');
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

  test('file name: class name or "N classes", plus the selection code', () {
    final from = DateTime(2026, 12, 1), to = DateTime(2026, 12, 16);
    ({int id, String name, bool archived}) c(int id, String name,
            [bool archived = false]) =>
        (id: id, name: name, archived: archived);
    String f(List<({int id, String name, bool archived})> cs) =>
        exportFileName(from, to, cs);

    expect(f([c(4, '11-A Maths')]),
        'Upasthiti 11-A Maths 2026-12-01 to 2026-12-16 (#4).xlsx');
    expect(f([c(7, '12-B Maths'), c(2, '11-A Maths')]),
        'Upasthiti 2 Classes 2026-12-01 to 2026-12-16 (#2,7).xlsx');
    expect(f([c(4, '11-A Maths', true)]),
        'Upasthiti 11-A Maths (Archived) 2026-12-01 to 2026-12-16 (#4).xlsx');
    expect(f([c(3, '12/B: Maths?')]),
        'Upasthiti 12-B- Maths- 2026-12-01 to 2026-12-16 (#3).xlsx');

    // Never the same name for different selections (renamed / reused names).
    expect(f([c(3, 'X')]), isNot(f([c(8, 'X')])));
    expect(f([c(4, 'X', true)]), isNot(f([c(9, 'X')])));
    expect(f([c(1, 'A'), c(2, 'B')]), isNot(f([c(1, 'A'), c(3, 'B')])));
    // Same selection in any order: same name (re-export replaces it).
    expect(f([c(2, 'A'), c(1, 'B')]), f([c(1, 'B'), c(2, 'A')]));

    // Codes: plain IDs up to the limit, then a 64-bit checksum.
    expect(selectionCode([3, 1, 2]), '1,2,3');
    final plain = [for (var i = 1; i <= 30; i++) 1000 + i]; // 149 chars
    expect(selectionCode(plain), plain.join(','));
    final longA = [for (var i = 1; i <= 40; i++) 1000 + i];
    final longB = [...longA.take(39), 2000];
    expect(selectionCode(longA), matches(RegExp(r'^h[0-9a-f]{16}$')));
    expect(selectionCode(longA), isNot(selectionCode(longB)));
    expect(selectionCode(longA.reversed.toList()), selectionCode(longA));
    // Even "select all" of 999 classes stays far under Android's 255 bytes.
    final all = [for (var i = 1; i <= 999; i++) c(i, 'Class $i')];
    expect(utf8.encode(f(all)).length, lessThan(80));
    // Longest one-class name (20 Devanagari letters) is fine too.
    expect(utf8.encode(f([c(999, 'क' * 20)])).length, lessThan(120));
  });

  test('share subject: class name or "N Classes", with readable dates', () {
    final from = DateTime(2026, 12, 1), to = DateTime(2026, 12, 16);
    expect(exportSubject(from, to, [(id: 4, name: '11-A Maths', archived: false)]),
        'Attendance: 11-A Maths, 1 Dec 2026 to 16 Dec 2026');
    expect(exportSubject(from, to, [(id: 4, name: '12/C', archived: true)]),
        'Attendance: 12/C (Archived), 1 Dec 2026 to 16 Dec 2026');
    expect(
        exportSubject(from, to, [
          (id: 2, name: 'A', archived: false),
          (id: 7, name: 'B', archived: false),
        ]),
        'Attendance: 2 Classes, 1 Dec 2026 to 16 Dec 2026');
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
