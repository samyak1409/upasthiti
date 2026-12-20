import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upasthiti/data/repository.dart';
import 'package:upasthiti/services/updater.dart';
import 'package:upasthiti/ui/update_prompt.dart';

import 'helpers.dart';

class FakeUpdates implements UpdatePlatform {
  String installed = '1.0.0';
  Release? latest;
  bool offline = false;
  int installs = 0;
  bool allowed = true;
  bool allowWhenAsked = false;
  int asked = 0;
  int downloads = 0;
  String fileSha = 'a' * 64;
  bool hasFile = false;
  bool installBreaks = false;

  @override
  Future<String> installedVersion() async => installed;

  @override
  Future<Release?> latestRelease() async {
    if (offline) throw Exception('offline');
    return latest;
  }

  @override
  Future<String> download(String url, void Function(double) onProgress) async {
    downloads++;
    hasFile = true;
    onProgress(1);
    return '/tmp/x.apk';
  }

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<bool> askToAllowInstall() async {
    asked++;
    return allowed = allowWhenAsked;
  }

  @override
  Future<String> sha256(String path) async => fileSha;

  @override
  Future<void> deleteDownload() async => hasFile = false;

  @override
  Future<void> install(String path) async {
    if (installBreaks) throw Exception('no installer');
    installs++;
  }
}

Release rel(String v, {String? sha}) =>
    Release(version: v, notes: 'Fixes', apkUrl: 'https://x/u.apk', sha256: sha);

void main() {
  test('whole-number versions', () {
    expect(isNewer('4', '3.0.0'), isTrue);
    expect(isNewer('3', '3.0.0'), isFalse);
    expect(shortVersion('3.0.0'), '3');
    expect(shortVersion('3.0.1'), '3.0.1');
  });

  test('isNewer compares numerically', () {
    expect(isNewer('1.0.10', '1.0.9'), isTrue);
    expect(isNewer('1.1', '1.0.5'), isTrue);
    expect(isNewer('1.0.0', '1.0.0'), isFalse);
    expect(isNewer('1.0.0', '1.0.1'), isFalse);
    expect(isNewer('2.0.0', '1.9.9+5'), isTrue);
  });

  test('parseRelease takes the tag and the APK asset', () {
    final r = parseRelease({
      'tag_name': 'v1.2.0',
      'body': ' notes ',
      'assets': [
        {'name': 'x.txt', 'browser_download_url': 'a'},
        {
          'name': 'upasthiti-1.2.0.apk',
          'browser_download_url': 'b',
          'digest': 'sha256:${'AB' * 32}',
        },
      ],
    })!;
    expect((r.version, r.notes, r.apkUrl), ('1.2.0', 'notes', 'b'));
    expect(r.sha256, 'ab' * 32);
    expect(parseRelease({'tag_name': 'v1', 'assets': []}), isNull);
  });

  group('24-hour rule', () {
    late Repository repo;
    late FakeUpdates fake;
    late DateTime now;
    late UpdateService s;
    setUp(() async {
      repo = await openTestRepo();
      fake = FakeUpdates();
      now = DateTime(2026, 12, 20, 9);
      s = UpdateService(repo: repo, platform: fake, now: () => now);
    });

    test('skippable until 24 h after the FIRST skip', () async {
      fake.latest = rel('1.0.1');
      expect(await s.check(), isNotNull);
      expect(await s.canSkip(), isTrue);
      await s.skip();
      now = now.add(const Duration(hours: 20));
      fake.latest = rel('1.0.2'); // a newer release doesn't restart the clock
      await s.skip();
      expect(await s.canSkip(), isTrue);
      now = now.add(const Duration(hours: 4));
      expect(await s.canSkip(), isFalse);
    });

    test('asks for install permission before downloading', () async {
      fake
        ..allowed = false
        ..allowWhenAsked = false;
      await expectLater(s.downloadAndInstall(rel('1.0.1'), (_) {}),
          throwsA(isA<InstallNotAllowed>()));
      expect((fake.asked, fake.downloads, fake.installs), (1, 0, 0));
      fake.allowWhenAsked = true;
      await s.downloadAndInstall(rel('1.0.1'), (_) {});
      expect((fake.asked, fake.downloads, fake.installs), (2, 1, 1));
    });

    test('a damaged download is deleted, never installed', () async {
      await expectLater(
          s.downloadAndInstall(rel('1.0.1', sha: 'b' * 64), (_) {}),
          throwsA(isA<ChecksumMismatch>()));
      expect((fake.installs, fake.hasFile), (0, false));
      await s.downloadAndInstall(rel('1.0.1', sha: 'a' * 64), (_) {});
      expect((fake.installs, fake.hasFile), (1, true));
    });

    test('an installer failure is not reported as a download failure',
        () async {
      fake.installBreaks = true;
      await expectLater(s.downloadAndInstall(rel('1.0.1'), (_) {}),
          throwsA(isA<InstallFailed>()));
    });

    test('being up to date deletes the downloaded APK', () async {
      fake
        ..hasFile = true
        ..latest = rel('1.0.0');
      expect(await s.check(), isNull);
      expect(fake.hasFile, isFalse);
    });

    test('being up to date resets it for the next update', () async {
      fake.latest = rel('1.0.1');
      await s.skip();
      now = now.add(const Duration(days: 2));
      fake.installed = '1.0.1';
      expect(await s.check(), isNull);
      expect(await s.canSkip(), isTrue);
    });
  });

  group('dialog', () {
    late Repository repo;
    late FakeUpdates fake;
    late UpdateService s;
    late DateTime now;

    Future<void> open(WidgetTester tester, {bool manual = false}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
                onPressed: () => checkForUpdate(c, s, manual: manual),
                child: const Text('go')),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    setUp(() async {
      resetUpdatePrompt();
      repo = await openTestRepo();
      fake = FakeUpdates()..latest = rel('1.0.1');
      now = DateTime(2026, 12, 20);
      s = UpdateService(repo: repo, platform: fake, now: () => now);
    });

    testWidgets('offers Later first, then only Update after 24 h',
        (tester) async {
      await open(tester);
      expect(find.text('Update available (version 1.0.1)'), findsOneWidget);
      await tester.tap(find.text('Later'));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pumpAndSettle();
      }
      expect(find.text('Update available (version 1.0.1)'), findsNothing);

      now = now.add(const Duration(hours: 25));
      await open(tester);
      expect(find.text('Later'), findsNothing);
      await tester.tap(find.text('Update'));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(fake.installs, 1);
      expect(find.text('Update available (version 1.0.1)'), findsOneWidget); // stays
      // Back without the update installed: Later is offered again.
      expect(find.text('Later'), findsOneWidget);
    });

    testWidgets('automatic check is silent when offline or up to date',
        (tester) async {
      fake.offline = true;
      await open(tester);
      expect(find.byType(AlertDialog), findsNothing);
      fake
        ..offline = false
        ..installed = '1.0.1';
      await open(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('manual check says when up to date', (tester) async {
      fake.installed = '1.0.1';
      await open(tester, manual: true);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('You have the latest version (1.0.1).'), findsOneWidget);
    });
  });
}
