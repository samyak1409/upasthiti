import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';

import '../data/dates.dart';
import '../data/repository.dart';

/// Builds a register-style .xlsx: one sheet per class.
///
///   Row 1  : "11-A Maths — 1 Dec 2026 to 16 Dec 2026"
///   Row 3  : Roll | Name | 01 Dec | 02 Dec | ... | Present | Absent | Days | %
///   Rows   : one per student, cells "P" / "A" / blank (not marked)
///   Last   : "Present" count per day
///
/// Only days on which attendance was actually taken become columns, so
/// Sundays and holidays don't appear as empty columns.
List<int> buildWorkbook(List<ClassReport> reports, DateTime from, DateTime to) {
  if (reports.isEmpty) throw ArgumentError('No classes to export.');

  final excel = Excel.createExcel();
  final defaultSheet = excel.getDefaultSheet()!;
  final usedNames = <String>{};
  final sheetNames = [
    for (final r in reports) _uniqueSheetName(r.className, usedNames),
  ];

  final titleStyle = CellStyle(bold: true, fontSize: 13);
  final headerStyle = CellStyle(
    bold: true,
    backgroundColorHex: ExcelColor.fromHexString('#FFD9E2F3'),
    horizontalAlign: HorizontalAlign.Center,
  );
  final headerLeft = headerStyle.copyWith(horizontalAlignVal: HorizontalAlign.Left);
  final presentStyle = CellStyle(
    horizontalAlign: HorizontalAlign.Center,
    fontColorHex: ExcelColor.fromHexString('#FF1E7B34'),
  );
  final absentStyle = CellStyle(
    bold: true,
    horizontalAlign: HorizontalAlign.Center,
    fontColorHex: ExcelColor.fromHexString('#FFC62828'),
  );
  final centered = CellStyle(horizontalAlign: HorizontalAlign.Center);
  final footerStyle = CellStyle(bold: true, horizontalAlign: HorizontalAlign.Center);

  for (var i = 0; i < reports.length; i++) {
    final r = reports[i];
    final name = sheetNames[i];
    if (i == 0 && name != defaultSheet) {
      excel.rename(defaultSheet, name);
    }
    final sheet = excel[name];

    void put(int col, int row, CellValue? v, [CellStyle? style]) {
      final idx = CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row);
      sheet.updateCell(idx, v, cellStyle: style);
    }

    put(0, 0,
        TextCellValue('${r.className} — ${mediumDay(from)} to ${mediumDay(to)}'),
        titleStyle);

    const headerRow = 2;
    final d = r.dates.length;
    put(0, headerRow, TextCellValue('Roll'), headerStyle);
    put(1, headerRow, TextCellValue('Name'), headerLeft);
    for (var j = 0; j < d; j++) {
      final day = parseDayKey(r.dates[j]);
      // Add the year when the period crosses a year (e.g. Apr–Mar session).
      put(2 + j, headerRow,
          TextCellValue(from.year == to.year ? shortDay(day) : shortDayYear(day)),
          headerStyle);
    }
    final totalsCol = 2 + d;
    put(totalsCol, headerRow, TextCellValue('Present'), headerStyle);
    put(totalsCol + 1, headerRow, TextCellValue('Absent'), headerStyle);
    put(totalsCol + 2, headerRow, TextCellValue('Days'), headerStyle);
    put(totalsCol + 3, headerRow, TextCellValue('%'), headerStyle);

    final presentPerDay = List<int>.filled(d, 0);
    var row = headerRow + 1;
    for (final s in r.students) {
      final m = r.marks[s.id] ?? const {};
      put(0, row, s.roll == null ? null : IntCellValue(s.roll!), centered);
      put(1, row, TextCellValue(s.archived ? '${s.name} (left)' : s.name));
      var p = 0, a = 0;
      for (var j = 0; j < d; j++) {
        final mark = m[r.dates[j]];
        if (mark == true) {
          p++;
          presentPerDay[j]++;
          put(2 + j, row, TextCellValue('P'), presentStyle);
        } else if (mark == false) {
          a++;
          put(2 + j, row, TextCellValue('A'), absentStyle);
        }
      }
      put(totalsCol, row, IntCellValue(p), centered);
      put(totalsCol + 1, row, IntCellValue(a), centered);
      put(totalsCol + 2, row, IntCellValue(p + a), centered);
      put(totalsCol + 3, row,
          p + a == 0 ? null : DoubleCellValue(_round1(100 * p / (p + a))),
          centered);
      row++;
    }

    if (d > 0) {
      put(1, row, TextCellValue('Present'), footerStyle.copyWith(
          horizontalAlignVal: HorizontalAlign.Left));
      for (var j = 0; j < d; j++) {
        put(2 + j, row, IntCellValue(presentPerDay[j]), footerStyle);
      }
    } else {
      put(1, row + 1,
          TextCellValue('No attendance was taken in this period.'));
    }

    sheet.setColumnWidth(0, 7);
    sheet.setColumnWidth(1, 28);
    for (var j = 0; j < d; j++) {
      sheet.setColumnWidth(2 + j, 8);
    }
    for (var k = 0; k < 4; k++) {
      sheet.setColumnWidth(totalsCol + k, 9);
    }
  }

  excel.setDefaultSheet(sheetNames.first);
  final bytes = excel.encode();
  if (bytes == null) throw StateError('Could not create the Excel file.');
  return bytes;
}

double _round1(double v) => (v * 10).roundToDouble() / 10;

/// Excel sheet names: max 31 chars, none of []:*?/\\, unique (case-insensitive).
String _uniqueSheetName(String raw, Set<String> used) {
  var base = raw.replaceAll(RegExp(r"[\[\]:*?/\\]"), '-').trim();
  base = base.replaceAll(RegExp(r"^'+|'+$"), '').trim();
  if (base.isEmpty) base = 'Class';
  if (base.length > 31) base = base.substring(0, 31);
  var name = base;
  var n = 2;
  while (used.contains(name.toLowerCase())) {
    final suffix = ' ($n)';
    name = base.length + suffix.length > 31
        ? base.substring(0, 31 - suffix.length) + suffix
        : base + suffix;
    n++;
  }
  used.add(name.toLowerCase());
  return name;
}

/// File name like
/// "Attendance 11-A Maths 2026-12-01 to 2026-12-16 #4.xlsx".
///
/// The `#…` code identifies the selected classes, so two different
/// selections never get the same name (an export is never silently replaced
/// by an unrelated one), while re-exporting the same selection and dates
/// gives the same name. The readable part is capped in bytes, so the whole
/// name stays well under Android's 255-byte limit.
String exportFileName(DateTime from, DateTime to,
    List<({int id, String name, bool archived})> classes) {
  final labels = [
    for (final c in classes)
      '${c.name.replaceAll(RegExp(r'[\\/:*?"<>|#]'), '-').trim()}'
          '${c.archived ? ' (archived)' : ''}',
  ];
  var who = labels.join(', ');
  if (_bytes(who) > _maxLabelBytes) {
    if (labels.length == 1) {
      who = _cutToBytes(who, _maxLabelBytes); // one very long class name
    } else {
      who = '${labels.first} and ${labels.length - 1} more';
      if (_bytes(who) > _maxLabelBytes) who = '${labels.length} classes';
    }
  }
  return 'Attendance $who ${dayKey(from)} to ${dayKey(to)} '
      '#${selectionCode([for (final c in classes) c.id])}.xlsx';
}

const int _maxLabelBytes = 120;

int _bytes(String s) => utf8.encode(s).length;

/// The longest prefix of [s] (whole characters) that fits in [max] bytes.
String _cutToBytes(String s, int max) {
  final out = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    if (_bytes('$out$ch') > max) break;
    out.write(ch);
  }
  return out.toString().trim();
}

/// Code for a set of class IDs. Normally the sorted IDs themselves ("4",
/// "2-5-7"), which is unique by construction. Only for very long lists,
/// "h" + 128 bits of SHA-256 of that list (32 hex characters): a different
/// selection with the same code is practically impossible. The "h" keeps
/// the two forms apart.
String selectionCode(List<int> ids) {
  final text = ([...ids]..sort()).join('-');
  if (text.length <= 40) return text;
  final digest = sha256.convert(utf8.encode(text)).bytes.take(16);
  return 'h${digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
}
