import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/dates.dart';
import '../data/repository.dart';

/// Attendance below this percentage counts as low (the usual school rule).
const double lowAttendancePercent = 75;

/// Optional parts of the Excel file. All on by default.
class ExcelOptions {
  const ExcelOptions({
    this.lowInRed = true,
    this.dailyTotals = true,
    this.clearerGrid = true,
    this.summarySheet = true,
  });

  /// Students below [lowAttendancePercent] get their name and % in red.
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
///   Header : Roll | Name | 1 Dec | 2 Dec | ... | Present | Absent | Days | %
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

bool _isLow(int p, int a) =>
    p + a > 0 && 100 * p / (p + a) < lowAttendancePercent;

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
        'P = Present, A = Absent${o.lowInRed ? ' · Red: below ${lowAttendancePercent.round()}%' : ''}'),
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
  put(totalsCol, headerRow, TextCellValue('Present'), st.header);
  put(totalsCol + 1, headerRow, TextCellValue('Absent'), st.header);
  put(totalsCol + 2, headerRow, TextCellValue('Days'), st.header);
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
    final isLow = o.lowInRed && _isLow(p, a);
    if (_isLow(p, a)) low++;
    sumP += p;
    sumA += a;
    put(0, row, s.roll == null ? null : IntCellValue(s.roll!), st.center);
    put(1, row, TextCellValue(s.archived ? '${s.name} (left)' : s.name),
        isLow ? st.nameLow : st.name);
    put(totalsCol, row, IntCellValue(p), st.center);
    put(totalsCol + 1, row, IntCellValue(a), st.center);
    put(totalsCol + 2, row, IntCellValue(p + a), st.center);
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
    'Below ${lowAttendancePercent.round()}%',
  ];
  for (var c = 0; c < headers.length; c++) {
    put(c, 2, TextCellValue(headers[c]), c == 0 ? st.headerLeft : st.header);
  }
  for (var i = 0; i < reports.length; i++) {
    final t = totals[i];
    final row = 3 + i;
    final isLow = o.lowInRed && _isLow(t.present, t.absent);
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
