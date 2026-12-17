import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/dates.dart';
import '../data/repository.dart';

/// Default low-attendance limit (the usual school rule). Changeable in
/// the Excel options.
const int defaultLowPercent = 75;

/// The limits offered in the Excel options.
const List<int> lowPercentChoices = [50, 55, 60, 65, 70, 75];

/// Optional parts of the Excel file. All on by default.
class ExcelOptions {
  const ExcelOptions({
    this.lowInRed = true,
    this.dailyTotals = true,
    this.clearerGrid = true,
    this.summarySheet = true,
    this.lowPercent = defaultLowPercent,
  });

  /// Attendance below this percentage counts as low (red names, the
  /// summary's "Below" column).
  final int lowPercent;

  /// Students below [lowPercent] get their name and % in red.
  final bool lowInRed;

  /// Rows at the bottom with Present / Absent / % present for each day.
  final bool dailyTotals;

  /// Weekday under each date, borders, shaded absences, % as "85.7%", a
  /// title across the sheet and a short legend.
  final bool clearerGrid;

  /// With several classes, a first sheet summarising each class.
  final bool summarySheet;
}

/// Builds a register-style .xlsx: one sheet per class (plus, optionally, a
/// summary sheet first when several classes are exported).
///
///   Title  : "11-A Maths — 1 Dec 2026 to 16 Dec 2026"
///   Legend : "P = Present, A = Absent · Red: below 75%"   (clearer grid)
///   Header : Roll | Name | 1 Dec | 2 Dec | ... | Total | Present | Absent | %
///   Weekday:             | Tue   | Wed   | ...                (clearer grid)
///   Rows   : one per student, cells "P" / "A" / blank (not marked)
///   Totals : Present / Absent / % present per day             (daily totals)
///
/// Only days on which attendance was actually taken become columns, so
/// Sundays and holidays don't appear as empty columns.
List<int> buildWorkbook(List<ClassReport> reports, DateTime from, DateTime to,
    {ExcelOptions options = const ExcelOptions()}) {
  if (reports.isEmpty) throw ArgumentError('No classes to export.');

  final excel = Excel.createExcel();
  final defaultSheet = excel.getDefaultSheet()!;
  final used = <String>{};
  final withSummary = options.summarySheet && reports.length > 1;
  final summaryName = withSummary ? _uniqueSheetName('Summary', used) : null;
  final sheetNames = [
    for (final r in reports) _uniqueSheetName(r.className, used),
  ];
  // Sheets appear in creation order: the renamed default sheet comes first.
  final firstName = summaryName ?? sheetNames.first;
  if (firstName != defaultSheet) excel.rename(defaultSheet, firstName);

  final st = _Styles(options.clearerGrid);
  final totals = [
    for (var i = 0; i < reports.length; i++)
      _writeClassSheet(excel[sheetNames[i]], reports[i], from, to, options, st),
  ];
  if (summaryName != null) {
    _writeSummary(excel[summaryName], reports, totals, from, to, options, st);
  }

  excel.setDefaultSheet(firstName);
  final bytes = excel.encode();
  if (bytes == null) throw StateError('Could not create the Excel file.');
  return bytes;
}

/// Totals of one class, for the summary sheet.
class _ClassTotals {
  _ClassTotals(this.students, this.days, this.present, this.absent, this.low);
  final int students, days, present, absent, low;
}

bool _isLow(int p, int a, int limit) =>
    p + a > 0 && 100 * p / (p + a) < limit;

class _Styles {
  _Styles(this.grid);

  /// Clearer-grid look (borders, shading, % format).
  final bool grid;

  static final _red = ExcelColor.fromHexString('#FFC62828');
  static final _green = ExcelColor.fromHexString('#FF1E7B34');
  static final _lightRed = ExcelColor.fromHexString('#FFFDE4E3');
  static final _headerFill = ExcelColor.fromHexString('#FFD9E2F3');
  static final _footerFill = ExcelColor.fromHexString('#FFF2F2F2');
  static final _grey = ExcelColor.fromHexString('#FF6B6B6B');
  static final _line = ExcelColor.fromHexString('#FFBFBFBF');

  CellStyle _s({
    bool bold = false,
    bool italic = false,
    int? fontSize,
    ExcelColor? font,
    ExcelColor? fill,
    HorizontalAlign align = HorizontalAlign.Center,
    bool percent = false,
  }) {
    final b = grid
        ? Border(borderStyle: BorderStyle.Thin, borderColorHex: _line)
        : null;
    return CellStyle(
      bold: bold,
      italic: italic,
      fontSize: fontSize,
      fontColorHex: font ?? ExcelColor.black,
      backgroundColorHex: fill ?? ExcelColor.none,
      horizontalAlign: align,
      leftBorder: b,
      rightBorder: b,
      topBorder: b,
      bottomBorder: b,
      numberFormat: percent && grid
          ? NumFormat.custom(formatCode: '0.0%')
          : NumFormat.standard_0,
    );
  }

  late final title = CellStyle(bold: true, fontSize: 13);
  late final legend = CellStyle(italic: true, fontColorHex: _grey);
  late final header = _s(bold: true, fill: _headerFill);
  late final headerLeft =
      _s(bold: true, fill: _headerFill, align: HorizontalAlign.Left);
  late final weekday =
      _s(italic: true, fontSize: 9, font: _grey, fill: _headerFill);
  late final name = _s(align: HorizontalAlign.Left);
  late final nameLow =
      _s(bold: true, font: _red, fill: _lightRed, align: HorizontalAlign.Left);
  late final center = _s();
  late final present = _s(font: _green);
  late final absent = _s(bold: true, font: _red, fill: grid ? _lightRed : null);
  late final pct = _s(percent: true);
  late final pctLow = _s(percent: true, bold: true, font: _red, fill: _lightRed);
  late final footer = _s(bold: true, fill: _footerFill);
  late final footerLeft =
      _s(bold: true, fill: _footerFill, align: HorizontalAlign.Left);
  late final footerPct = _s(bold: true, fill: _footerFill, percent: true);

  /// A percentage cell value: a fraction shown as "85.7%" in the clearer
  /// grid, otherwise a plain number like 85.7.
  CellValue percentValue(int p, int total) => grid
      ? DoubleCellValue((p / total * 1000).roundToDouble() / 1000)
      : DoubleCellValue(_round1(100 * p / total));
}

_ClassTotals _writeClassSheet(Sheet sheet, ClassReport r, DateTime from,
    DateTime to, ExcelOptions o, _Styles st) {
  void put(int col, int row, CellValue? v, [CellStyle? style]) => sheet
      .updateCell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
          v, cellStyle: style);

  final d = r.dates.length;
  final totalsCol = 2 + d;
  final lastCol = totalsCol + 3;

  put(0, 0, TextCellValue('${r.className} — ${mediumDay(from)} to ${mediumDay(to)}'),
      st.title);
  if (o.clearerGrid) {
    sheet.merge(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: lastCol, rowIndex: 0));
    put(0, 1, TextCellValue(
        'P = Present, A = Absent${o.lowInRed ? ' · Red: below ${o.lowPercent}%' : ''}'),
        st.legend);
  }

  const headerRow = 2;
  put(0, headerRow, TextCellValue('Roll'), st.header);
  put(1, headerRow, TextCellValue('Name'), st.headerLeft);
  for (var j = 0; j < d; j++) {
    final day = parseDayKey(r.dates[j]);
    // Add the year when the period crosses a year (e.g. Apr–Mar session).
    put(2 + j, headerRow,
        TextCellValue(from.year == to.year ? shortDay(day) : shortDayYear(day)),
        st.header);
  }
  put(totalsCol, headerRow, TextCellValue('Total'), st.header);
  put(totalsCol + 1, headerRow, TextCellValue('Present'), st.header);
  put(totalsCol + 2, headerRow, TextCellValue('Absent'), st.header);
  put(totalsCol + 3, headerRow, TextCellValue('%'), st.header);

  var row = headerRow + 1;
  if (o.clearerGrid) {
    put(0, row, null, st.weekday);
    put(1, row, null, st.weekday);
    for (var j = 0; j < d; j++) {
      put(2 + j, row, TextCellValue(DateFormat('EEE').format(parseDayKey(r.dates[j]))),
          st.weekday);
    }
    for (var k = 0; k < 4; k++) {
      put(totalsCol + k, row, null, st.weekday);
    }
    row++;
  }

  final presentPerDay = List<int>.filled(d, 0);
  final absentPerDay = List<int>.filled(d, 0);
  var sumP = 0, sumA = 0, low = 0;
  for (final s in r.students) {
    final m = r.marks[s.id] ?? const {};
    var p = 0, a = 0;
    for (var j = 0; j < d; j++) {
      final mark = m[r.dates[j]];
      if (mark == true) {
        p++;
        presentPerDay[j]++;
        put(2 + j, row, TextCellValue('P'), st.present);
      } else if (mark == false) {
        a++;
        absentPerDay[j]++;
        put(2 + j, row, TextCellValue('A'), st.absent);
      } else {
        put(2 + j, row, null, st.center); // keeps the grid's borders
      }
    }
    final isLow = o.lowInRed && _isLow(p, a, o.lowPercent);
    if (_isLow(p, a, o.lowPercent)) low++;
    sumP += p;
    sumA += a;
    put(0, row, IntCellValue(s.roll), st.center);
    put(1, row, TextCellValue(s.archived ? '${s.name} (Left)' : s.name),
        isLow ? st.nameLow : st.name);
    put(totalsCol, row, IntCellValue(p + a), st.center);
    put(totalsCol + 1, row, IntCellValue(p), st.center);
    put(totalsCol + 2, row, IntCellValue(a), st.center);
    put(totalsCol + 3, row, p + a == 0 ? null : st.percentValue(p, p + a),
        isLow ? st.pctLow : st.pct);
    row++;
  }

  if (d == 0) {
    put(1, row + 1, TextCellValue('No attendance was taken in this period.'));
  } else if (o.dailyTotals) {
    void totalsRow(String label, CellValue? Function(int j) value,
        [CellStyle? style]) {
      put(0, row, null, st.footer);
      put(1, row, TextCellValue(label), st.footerLeft);
      for (var j = 0; j < d; j++) {
        put(2 + j, row, value(j), style ?? st.footer);
      }
      for (var k = 0; k < 4; k++) {
        put(totalsCol + k, row, null, st.footer);
      }
      row++;
    }

    totalsRow('Present', (j) => IntCellValue(presentPerDay[j]));
    totalsRow('Absent', (j) => IntCellValue(absentPerDay[j]));
    totalsRow(
        '% present',
        (j) {
          final n = presentPerDay[j] + absentPerDay[j];
          return n == 0 ? null : st.percentValue(presentPerDay[j], n);
        },
        st.footerPct);
  }

  sheet.setColumnWidth(0, 7);
  sheet.setColumnWidth(1, 28);
  for (var j = 0; j < d; j++) {
    sheet.setColumnWidth(2 + j, 8);
  }
  for (var k = 0; k < 4; k++) {
    sheet.setColumnWidth(totalsCol + k, 9);
  }
  return _ClassTotals(r.students.length, d, sumP, sumA, low);
}

void _writeSummary(Sheet sheet, List<ClassReport> reports,
    List<_ClassTotals> totals, DateTime from, DateTime to, ExcelOptions o,
    _Styles st) {
  void put(int col, int row, CellValue? v, [CellStyle? style]) => sheet
      .updateCell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
          v, cellStyle: style);

  put(0, 0, TextCellValue('Summary — ${mediumDay(from)} to ${mediumDay(to)}'),
      st.title);
  if (o.clearerGrid) {
    sheet.merge(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 0));
  }
  final headers = [
    'Class',
    'Students',
    'Days taken',
    'Overall %',
    'Below ${o.lowPercent}%',
  ];
  for (var c = 0; c < headers.length; c++) {
    put(c, 2, TextCellValue(headers[c]), c == 0 ? st.headerLeft : st.header);
  }
  for (var i = 0; i < reports.length; i++) {
    final t = totals[i];
    final row = 3 + i;
    final isLow = o.lowInRed && _isLow(t.present, t.absent, o.lowPercent);
    put(0, row, TextCellValue(reports[i].className),
        isLow ? st.nameLow : st.name);
    put(1, row, IntCellValue(t.students), st.center);
    put(2, row, IntCellValue(t.days), st.center);
    final marked = t.present + t.absent;
    put(3, row, marked == 0 ? null : st.percentValue(t.present, marked),
        isLow ? st.pctLow : st.pct);
    put(4, row, IntCellValue(t.low), st.center);
  }
  sheet.setColumnWidth(0, 28);
  for (var c = 1; c < headers.length; c++) {
    sheet.setColumnWidth(c, 12);
  }
}

double _round1(double v) => (v * 10).roundToDouble() / 10;

/// Excel sheet names: at most 31 characters (Excel refuses longer ones),
/// none of []:*?/\\, unique (case-insensitive). Class names are limited to
/// 20 characters, but names are still cut here in case that limit changes.
String _uniqueSheetName(String raw, Set<String> used) {
  var base = raw.replaceAll(RegExp(r"[\[\]:*?/\\]"), '-').trim();
  base = base.replaceAll(RegExp(r"^'+|'+$"), '').trim();
  if (base.isEmpty) base = 'Class';
  // Excel refuses a sheet named "History" (it reserves that name).
  if (base.toLowerCase() == 'history') base = 'History class';
  if (base.length > 31) base = _cut(base, 31);
  var name = base;
  var n = 2;
  while (used.contains(name.toLowerCase())) {
    final suffix = ' (${n++})';
    name = base.length + suffix.length > 31
        ? _cut(base, 31 - suffix.length) + suffix
        : base + suffix;
  }
  used.add(name.toLowerCase());
  return name;
}

/// The first [max] UTF-16 units of [s], never splitting an emoji (a
/// surrogate pair), without a trailing apostrophe (Excel refuses sheet
/// names ending in one) or trailing spaces.
String _cut(String s, int max) {
  var out = s.substring(0, max);
  final last = out.codeUnitAt(out.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) out = out.substring(0, max - 1);
  return out.replaceAll(RegExp(r"[' ]+$"), '');
}

/// File name, e.g.
///   one class:   "Upasthiti 11-A Maths 2026-12-01 to 2026-12-16 (#4).xlsx"
///   several:     "Upasthiti 3 Classes 2026-12-01 to 2026-12-16 (#2,4,7).xlsx"
///
/// The `(#…)` code is the selected classes' IDs, so re-exporting the same
/// selection and dates replaces the older file, while a different selection
/// never gets the same name (even if a class was renamed or a name reused).
String exportFileName(DateTime from, DateTime to,
    List<({int id, String name, bool archived})> classes) {
  final String who;
  if (classes.length == 1) {
    final c = classes.single;
    // Characters Android doesn't allow in file names become "-".
    who = '${c.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-').trim()}'
        '${c.archived ? ' (Archived)' : ''}';
  } else {
    who = '${classes.length} Classes';
  }
  return 'Upasthiti $who ${dayKey(from)} to ${dayKey(to)} '
      '(#${selectionCode([for (final c in classes) c.id])}).xlsx';
}

/// Email subject when sharing, e.g.
///   "Attendance: 11-A Maths, 1 Dec 2026 to 16 Dec 2026"
///   "Attendance: 3 Classes, 1 Dec 2026 to 16 Dec 2026"
String exportSubject(DateTime from, DateTime to,
    List<({int id, String name, bool archived})> classes) {
  final who = classes.length == 1
      ? '${classes.single.name}${classes.single.archived ? ' (Archived)' : ''}'
      : '${classes.length} Classes';
  return 'Attendance: $who, ${mediumDay(from)} to ${mediumDay(to)}';
}

/// Code for a set of class IDs: the sorted IDs ("4", "2,4,7"). Only if that
/// would be very long (a "select all" over many years), a short checksum of
/// it instead ("h" + 16 hex digits), keeping the file name well under
/// Android's 255-byte limit.
String selectionCode(List<int> ids) {
  final text = ([...ids]..sort()).join(',');
  if (text.length <= maxPlainCode) return text;
  // 64-bit FNV-1a: tiny, stable, and spreads different lists apart.
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(text)) {
    h = (h ^ b) * 0x100000001b3;
  }
  // As 16 hex digits (two 32-bit halves: Dart ints are signed).
  String hex(int v) => (v & 0xffffffff).toRadixString(16).padLeft(8, '0');
  return 'h${hex(h >> 32)}${hex(h)}';
}

/// Longest plain code (about 30 classes) before the checksum is used.
const int maxPlainCode = 150;
