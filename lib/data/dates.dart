import 'package:intl/intl.dart';

/// A day key is a local calendar date formatted as `yyyy-MM-dd`.
/// Lexicographic order equals chronological order, so SQL range queries
/// (`date BETWEEN ? AND ?`) work directly on the strings.
final DateFormat _keyFormat = DateFormat('yyyy-MM-dd');

String dayKey(DateTime d) => _keyFormat.format(DateTime(d.year, d.month, d.day));

DateTime parseDayKey(String key) => _keyFormat.parseStrict(key);

/// The current time. Tests replace this to simulate the date changing.
DateTime Function() clockNow = DateTime.now;

DateTime today() {
  final now = clockNow();
  return DateTime(now.year, now.month, now.day);
}

/// How long until the next midnight (local time), plus a small margin.
Duration untilNextDay() {
  final now = clockNow();
  return DateTime(now.year, now.month, now.day + 1)
          .difference(now) +
      const Duration(seconds: 1);
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Earliest day attendance can be taken or exported for.
final DateTime firstDay = DateTime(2000);

/// The calendar day [days] away from [d] (calendar arithmetic, not 24-hour
/// steps, so it is right even where clocks change for daylight saving).
DateTime addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "Wed, 16 Dec 2026"
String longDay(DateTime d) => DateFormat('EEE, d MMM yyyy').format(d);

/// "16 Dec"
String shortDay(DateTime d) => DateFormat('d MMM').format(d);

/// "16 Dec 2026"
String mediumDay(DateTime d) => DateFormat('d MMM yyyy').format(d);

/// "16 Dec '26"
String shortDayYear(DateTime d) => DateFormat("d MMM ''yy").format(d);

/// First day of the school session containing [now], for a session that
/// starts on the 1st of [startMonth] (1 = January … 12 = December).
DateTime sessionStart(DateTime now, int startMonth) =>
    DateTime(now.month >= startMonth ? now.year : now.year - 1, startMonth, 1);
