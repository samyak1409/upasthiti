/// Roll number rules, shared by the data layer and the add/edit screens.
///
/// - Every student has a roll number, 1–999.
/// - It is unique among the class's current students (removed students
///   don't count, so a new student may reuse a removed student's number).
library;

const int maxRollNumber = 999;

/// A roll number rule was broken. [message] is shown to the user as is.
class RollNumberException extends FormatException {
  const RollNumberException(super.message);
}

/// The problem with giving one student [roll], or null if it's fine.
/// [taken] maps roll numbers used by the class's other current students
/// to their names.
String? rollProblem(int? roll, Map<int, String> taken) {
  if (roll == null) return 'Roll no. is required.';
  if (roll < 1 || roll > maxRollNumber) {
    return 'Roll no. must be 1–$maxRollNumber.';
  }
  final holder = taken[roll];
  if (holder != null) return 'Roll $roll is taken by $holder.';
  return null;
}

/// A free roll number to suggest: the one after the highest taken, or the
/// lowest free one if that would pass [maxRollNumber]. Null if all are taken.
int? nextFreeRoll(Map<int, String> taken) {
  final next =
      taken.isEmpty ? 1 : taken.keys.reduce((a, b) => a > b ? a : b) + 1;
  if (next <= maxRollNumber) return next;
  for (var r = 1; r <= maxRollNumber; r++) {
    if (!taken.containsKey(r)) return r;
  }
  return null;
}

/// Problems with giving these students these roll numbers (empty = fine).
List<String> rollProblems(List<int?> rolls, Map<int, String> taken) {
  final problems = <String>[];
  final seen = <int>{};
  for (final r in rolls) {
    final p = rollProblem(r, taken);
    if (p != null) {
      problems.add(p);
    } else if (!seen.add(r!)) {
      problems.add('Roll $r is used twice.');
    }
  }
  return problems;
}
