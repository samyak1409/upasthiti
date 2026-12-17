import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/dates.dart';
import 'package:upasthiti/data/sample_data.dart';
import 'package:upasthiti/ui/crafted_by.dart';

import 'helpers.dart';

void main() {
  final today = DateTime(2026, 12, 17); // a Thursday

  for (final seed in [1, 2, 3, 42]) {
    test('sample data (seed $seed) looks like a real month', () {
      final d = buildSampleData(today: today, random: Random(seed));
      final classes = (d['classes'] as List).cast<Map<String, Object?>>();
      final students = (d['students'] as List).cast<Map<String, Object?>>();
      final marks = (d['attendance'] as List).cast<Map<String, Object?>>();

      // Four current Maths classes (two 11th, two 12th) + one archived.
      expect([for (final c in classes) if (c['archived'] == 0) c['name']],
          ['11-A Maths', '11-B Maths', '12-A Maths', '12-B Maths']);
      expect(classes.where((c) => c['archived'] == 1), hasLength(1));

      // 30–40 students each, rolls 1..n.
      for (final c in classes) {
        final s = students.where((s) => s['class_id'] == c['id']).toList();
        expect(s.length, inInclusiveRange(30, 40));
        expect([for (final x in s) x['roll']],
            [for (var i = 1; i <= s.length; i++) i]);
      }

      // Last 30 days, never today, never a Tuesday, 2–3 other holidays.
      final dates = {for (final m in marks) m['date'] as String};
      final first = dayKey(addDays(today, -30)), last = dayKey(addDays(today, -1));
      expect(dates.every((k) => k.compareTo(first) >= 0 && k.compareTo(last) <= 0),
          isTrue);
      expect(dates.contains(dayKey(today)), isFalse);
      expect(dates.any((k) => parseDayKey(k).weekday == DateTime.tuesday), isFalse);
      final tuesdays = [
        for (var i = 1; i <= 30; i++)
          if (addDays(today, -i).weekday == DateTime.tuesday) i,
      ].length;
      expect(30 - tuesdays - dates.length, inInclusiveRange(2, 3));

      // One student who left, with only earlier marks; some low attenders.
      final leaver = students.singleWhere((s) => s['archived'] == 1);
      final leaverDays = marks.where((m) => m['student_id'] == leaver['id']);
      expect(leaverDays, isNotEmpty);
      expect(leaverDays.length, lessThan(dates.length));
      for (final c in classes.where((c) => c['archived'] == 0)) {
        final ids = {
          for (final s in students)
            if (s['class_id'] == c['id']) s['id'],
        };
        var low = 0;
        for (final id in ids) {
          final m = marks.where((m) => m['student_id'] == id).toList();
          final p = m.where((x) => x['present'] == 1).length;
          if (m.isNotEmpty && p / m.length < 0.75) low++;
        }
        expect(low, greaterThan(0), reason: 'red highlighting should show');
      }
    });
  }

  test('seeds only an app with no classes, through the checked path',
      () async {
    final repo = await openTestRepo();
    expect(await seedSampleDataIfEmpty(repo, today: today, random: Random(7)),
        isTrue);
    expect(await repo.classes(), hasLength(4));
    expect(await repo.classes(archived: true), hasLength(1));
    final before = await repo.dump();
    expect(await seedSampleDataIfEmpty(repo, today: today), isFalse);
    expect(await repo.dump(), before); // untouched

    // Even a single archived class counts as "has data".
    final other = await openTestRepo();
    final c = await other.addClass('X');
    await other.setClassArchived(c, true);
    expect(await seedSampleDataIfEmpty(other, today: today), isFalse);
    await other.close();
    await repo.close();
  });

  group('TapRun (seven taps, 1 s window)', () {
    final t0 = DateTime(2026);
    test('the seventh tap triggers, not the sixth; pauses start over', () {
      final run = TapRun();
      for (var i = 0; i < 6; i++) {
        expect(run.tap(t0.add(Duration(milliseconds: 200 * i))), isFalse);
      }
      expect(run.tap(t0.add(const Duration(milliseconds: 1200))), isTrue);

      final paused = TapRun();
      for (var i = 0; i < 6; i++) {
        paused.tap(t0.add(Duration(milliseconds: 200 * i)));
      }
      // Gap of more than a second: the run starts over at 1.
      expect(paused.tap(t0.add(const Duration(seconds: 3))), isFalse);
      expect(paused.taps, 1);
    });

    test('a gap of exactly 1 s continues; the 8th tap is not a first tap', () {
      final run = TapRun();
      var t = t0;
      for (var i = 0; i < 7; i++) {
        run.tap(t);
        t = t.add(CraftedBy.tapGap);
      }
      expect(run.taps, 7);
      run.tap(t);
      expect(run.taps, 8);
    });
  });
}
