import 'dart:math';

import 'dates.dart';
import 'repository.dart';

/// Realistic sample data for testing: seven taps on the maker's mark load it
/// into an EMPTY app (see `CraftedBy`), so the screens, the Excel export and
/// the backups can be seen with real-looking data without typing it in.
///
/// What it contains (Samyak, 2026-12-17):
/// - Banasthali University is a women's university, so all names are
///   female.
/// - Four current Maths classes, two in 11th and two in 12th, with 30–40
///   students each, numbered 1, 2, 3… in alphabetical order.
/// - Attendance for the last 30 days, **never today** (today stays empty so
///   marking can be tried), skipping holidays: **every Tuesday** (Banasthali
///   University's weekly holiday) plus 2–3 random other days, the same for
///   every class since a holiday applies to the whole school.
/// - Mostly regular students (about 85–98% present) and 2–3 per class who
///   attend rarely (55–72%), so the "below 75%" red highlighting shows.
/// - One student in 11-A who left mid-month: removed, with their earlier
///   attendance kept (shows as "(Left)" in Excel).
/// - One archived class with attendance for the older half of the period.
Map<String, Object?> buildSampleData({required DateTime today, Random? random}) {
  final rng = random ?? Random();
  final days = <DateTime>[
    for (var i = 30; i >= 1; i--) addDays(dateOnly(today), -i),
  ];
  final candidates =
      days.where((d) => d.weekday != DateTime.tuesday).toList()..shuffle(rng);
  final extraHolidays = candidates.take(2 + rng.nextInt(2)).toSet();
  final schoolDays = [
    for (final d in days)
      if (d.weekday != DateTime.tuesday && !extraHolidays.contains(d)) d,
  ];

  final classes = <Map<String, Object?>>[];
  final students = <Map<String, Object?>>[];
  final attendance = <Map<String, Object?>>[];
  var classId = 0, studentId = 0;

  void addClass(String name, {bool archived = false, int? lastDays}) {
    final cid = ++classId;
    classes.add({'id': cid, 'name': name, 'archived': archived ? 1 : 0});
    final names = _uniqueNames(rng, 30 + rng.nextInt(11))..sort();
    // An archived class only has the older part of the period.
    final taught = lastDays == null ? schoolDays : schoolDays.take(lastDays);
    final rarelyThere = {
      for (final i in (List.generate(names.length, (i) => i)..shuffle(rng))
          .take(2 + rng.nextInt(2)))
        i,
    };
    // The student in 11-A who left: an early roll number, leaving mid-month.
    final leaverIndex = name == '11-A Maths' ? 6 : -1;
    for (var i = 0; i < names.length; i++) {
      final sid = ++studentId;
      final leaves = i == leaverIndex;
      students.add({
        'id': sid,
        'class_id': cid,
        'name': names[i],
        'roll': i + 1,
        'archived': leaves ? 1 : 0,
      });
      final rate = rarelyThere.contains(i)
          ? 0.55 + rng.nextDouble() * 0.17
          : 0.85 + rng.nextDouble() * 0.13;
      final attended = leaves ? taught.take(schoolDays.length ~/ 2) : taught;
      for (final d in attended) {
        attendance.add({
          'student_id': sid,
          'date': dayKey(d),
          'present': rng.nextDouble() < rate ? 1 : 0,
        });
      }
    }
  }

  addClass('11-A Maths');
  addClass('11-B Maths');
  addClass('12-A Maths');
  addClass('12-B Maths');
  addClass('12-C Maths (Old)', archived: true, lastDays: schoolDays.length ~/ 2);

  return {'classes': classes, 'students': students, 'attendance': attendance};
}

/// Loads [buildSampleData] into the app, but **only if it has no classes**
/// at all (current or archived). Returns false, doing nothing, otherwise.
/// Goes through [Repository.replaceAll], so it is one transaction and is
/// checked by the same rules as any restored backup.
Future<bool> seedSampleDataIfEmpty(Repository repo,
    {DateTime? today, Random? random}) async {
  if (await repo.hasAnyData()) return false; // cheap early exit
  // Checked again and inserted in one transaction, deleting nothing.
  return repo.replaceAll(
      buildSampleData(today: today ?? dateOnly(clockNow()), random: random),
      onlyIfEmpty: true);
}

/// [count] distinct "First Last" names.
List<String> _uniqueNames(Random rng, int count) {
  final names = <String>{};
  while (names.length < count) {
    names.add('${_first[rng.nextInt(_first.length)]} '
        '${_last[rng.nextInt(_last.length)]}');
  }
  return names.toList();
}

const _first = [
  'Aadhya', 'Aditi', 'Akanksha', 'Ananya', 'Anika', 'Anjali', 'Aradhya',
  'Avni', 'Bhavya', 'Charu', 'Deepika', 'Diya', 'Divya', 'Garima', 'Isha',
  'Ishita', 'Jiya', 'Kavya', 'Khushi', 'Kritika', 'Mahi', 'Mansi', 'Meera',
  'Muskan', 'Naina', 'Neha', 'Nidhi', 'Nisha', 'Pari', 'Pooja', 'Prachi',
  'Priya', 'Radhika', 'Ria', 'Riya', 'Sakshi', 'Sanjana', 'Sara', 'Shreya',
  'Simran', 'Sneha', 'Tanvi', 'Tanya', 'Trisha', 'Vedika', 'Yashika',
];

const _last = [
  'Agarwal', 'Bansal', 'Bhatt', 'Chauhan', 'Choudhary', 'Gupta', 'Jain',
  'Joshi', 'Kumar', 'Mathur', 'Meena', 'Mehta', 'Mishra', 'Pandey', 'Patel',
  'Rathore', 'Saxena', 'Sharma', 'Shekhawat', 'Singh', 'Soni', 'Srivastava',
  'Tiwari', 'Verma', 'Yadav',
];
