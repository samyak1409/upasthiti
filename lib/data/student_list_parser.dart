/// Parses a pasted list of students, one per line.
///
/// Accepted line formats (roll number is optional):
///   `Aarav Sharma`
///   `12 Aarav Sharma`   `12. Aarav Sharma`   `12) Aarav`   `12 - Aarav`
///   `12, Aarav`         `12<TAB>Aarav`  (copied from Excel)
///
/// Lines without a roll number get the next number after the highest one
/// seen so far (starting after [currentMaxRoll]). Blank lines are skipped.
List<({String name, int? roll})> parseStudentList(String text,
    {int currentMaxRoll = 0}) {
  final withRoll = RegExp(r'^(\d{1,6})(?:\s*[.,):\-]\s*|\s+)(\S.*)$');
  final result = <({String name, int? roll})>[];
  var maxRoll = currentMaxRoll;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (line.isEmpty) continue;
    final m = withRoll.firstMatch(line);
    final int roll;
    final String name;
    if (m != null) {
      roll = int.parse(m.group(1)!);
      name = m.group(2)!.trim();
    } else {
      roll = maxRoll + 1;
      name = line;
    }
    // Skip lines that are only a number (e.g. a stray Excel cell).
    if (name.isEmpty || RegExp(r'^[\d.,):\-\s]+$').hasMatch(name)) continue;
    if (roll > maxRoll) maxRoll = roll;
    result.add((name: name, roll: roll));
  }
  return result;
}
