import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/services/backup.dart';
import 'package:upasthiti/ui/restore_prompt.dart';

void main() {
  BackupSummary s(int c, int st, DateTime? d) =>
      BackupSummary(classes: c, students: st, lastAttendance: d);

  Future<void> show(
    WidgetTester tester,
    BackupSummary app,
    BackupSummary file,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BackupComparison(app: app, file: file),
        ),
      ),
    );
  }

  testWidgets('no attendance reads "Not yet", never "None"', (tester) async {
    await show(tester, s(1, 2, null), s(1, 2, null));
    expect(find.text('Not yet'), findsNWidgets(2));
    expect(find.textContaining('None'), findsNothing);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
  });

  testWidgets('older backup warns with the date', (tester) async {
    await show(
      tester,
      s(5, 181, DateTime(2026, 12, 16)),
      s(5, 181, DateTime(2026, 8, 12)),
    );
    expect(
      find.text(
        'This backup is older. Attendance after 12 Aug 2026 will '
        'be lost.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('backup without attendance warns plainly', (tester) async {
    await show(tester, s(5, 181, DateTime(2026, 12, 16)), s(5, 181, null));
    expect(
      find.text(
        'This backup has no attendance. All attendance in the app '
        'will be lost.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('None'), findsNothing);
  });

  testWidgets('fewer classes or students only: says so', (tester) async {
    await show(
      tester,
      s(5, 181, DateTime(2026, 12, 16)),
      s(4, 181, DateTime(2026, 12, 16)),
    );
    expect(
      find.text('This backup has fewer classes or students than the app.'),
      findsOneWidget,
    );
  });

  for (final withData in [false, true]) {
    testWidgets('folder-backup dialog fits a small phone at 2x text '
        '(app ${withData ? 'has data' : 'empty'})', (tester) async {
      tester.view.physicalSize = const Size(720, 1280); // 360 x 640 dp
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final found = FoundBackup(
        bytes: Uint8List(0),
        createdAt: DateTime(2026, 12, 17, 19, 5),
        summary: s(12, 412, DateTime(2026, 12, 16)),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => askFolderBackup(
                context,
                found,
                withData ? s(13, 420, DateTime(2026, 12, 17)) : null,
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text(withData ? 'Keep current app data' : 'Restore it'),
        findsOneWidget,
      );
      // Buttons don't overlap.
      final labels = withData
          ? ['Keep current app data', 'Keep backup data', 'Cancel']
          : ['Restore it', 'Delete it and start fresh'];
      for (var i = 0; i + 1 < labels.length; i++) {
        final a = tester.getRect(
          find.ancestor(
            of: find.text(labels[i]),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        final b = tester.getRect(
          find.ancestor(
            of: find.text(labels[i + 1]),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(a.bottom <= b.top, isTrue, reason: '${labels[i]} overlaps');
      }
    });
  }

  testWidgets('restore confirmation fits a small phone at 2x text',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final file = FoundBackup(
        bytes: Uint8List(0),
        createdAt: DateTime(2026, 8, 12),
        summary: s(4, 150, DateTime(2026, 8, 12)));
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              confirmRestore(context, file, s(5, 181, DateTime(2026, 12, 16))),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Replace app data'), findsOneWidget);
  });

  testWidgets('in the folder dialog the loss is said to be conditional',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BackupComparison(
                app: s(5, 181, DateTime(2026, 12, 16)),
                file: s(5, 181, DateTime(2026, 8, 12)),
                choice: true))));
    expect(
        find.text('This backup is older. If you keep it, attendance after '
            '12 Aug 2026 will be lost.'),
        findsOneWidget);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BackupComparison(
                app: s(5, 181, DateTime(2026, 12, 16)),
                file: s(5, 181, null),
                choice: true))));
    expect(
        find.text('This backup has no attendance. If you keep it, all '
            'attendance in the app will be lost.'),
        findsOneWidget);
  });
}
