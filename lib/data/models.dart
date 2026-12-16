/// Plain data classes. Dates are always local calendar days stored as
/// `yyyy-MM-dd` strings (see `dates.dart`), never timestamps, so a record
/// can never drift to another day because of time zones.
library;

class SchoolClass {
  const SchoolClass({
    required this.id,
    required this.name,
    required this.archived,
  });

  final int id;
  final String name;
  final bool archived;
}

class Student {
  const Student({
    required this.id,
    required this.classId,
    required this.name,
    required this.roll,
    required this.archived,
  });

  final int id;
  final int classId;
  final String name;

  /// Optional roll number. Students are listed by roll, then by name.
  final int? roll;
  final bool archived;
}

/// Today's (or any day's) progress for one class, shown on the home screen.
class DaySummary {
  const DaySummary({
    required this.total,
    required this.present,
    required this.absent,
  });

  /// Active students in the class.
  final int total;
  final int present;
  final int absent;

  int get marked => present + absent;
  bool get notStarted => marked == 0;
  bool get complete => total > 0 && marked >= total;
}
