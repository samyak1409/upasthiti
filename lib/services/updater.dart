import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../data/repository.dart';

/// Where releases are published (GitHub Releases of this repo).
const String releasesRepo = 'samyak1409/upasthiti';

/// How long a skipped update stays skippable. Counted from the FIRST skip,
/// so newer releases never restart the clock.
const Duration skipGrace = Duration(hours: 24);

/// A published release newer than the installed app.
class Release {
  const Release({
    required this.version,
    required this.notes,
    required this.apkUrl,
    this.sha256,
  });

  /// e.g. "1.0.2" (the tag without its leading "v").
  final String version;
  final String notes;
  final String apkUrl;

  /// GitHub's SHA-256 of the APK (lowercase hex), when it gives one.
  final String? sha256;
}

/// Thrown when "Install unknown apps" is still not allowed.
class InstallNotAllowed implements Exception {}

/// Thrown when the downloaded file doesn't match GitHub's checksum.
class ChecksumMismatch implements Exception {}

/// Thrown when Android's installer could not be opened.
class InstallFailed implements Exception {}

/// Talks to GitHub and to Android. Replaced by a fake in tests.
abstract class UpdatePlatform {
  Future<String> installedVersion();

  /// The latest published release (drafts and pre-releases are ignored),
  /// or null if none has an APK.
  Future<Release?> latestRelease();

  /// Downloads [url] and returns the file's path.
  Future<String> download(String url, void Function(double) onProgress);

  /// Whether Android lets this app install updates ("Install unknown apps").
  Future<bool> canInstall();

  /// Opens that setting; true if it is allowed when the user comes back.
  Future<bool> askToAllowInstall();

  /// SHA-256 of the file at [path], lowercase hex.
  Future<String> sha256(String path);

  /// Opens Android's installer for the downloaded APK.
  Future<void> install(String path);

  /// Deletes the downloaded APK, if any.
  Future<void> deleteDownload();
}

class UpdateService {
  UpdateService({required this.repo, required this.platform, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final Repository repo;
  final UpdatePlatform platform;
  final DateTime Function() _now;

  static const _kFirstSkip = 'update_first_skip';

  /// A newer release, or null when the app is up to date. Throws when the
  /// check itself fails (offline, GitHub unreachable).
  Future<Release?> check() async {
    final latest = await platform.latestRelease();
    final installed = await platform.installedVersion();
    if (latest == null || !isNewer(latest.version, installed)) {
      // Up to date: a later update gets its own 24 hours again, and the
      // APK it was installed from is no longer needed.
      await repo.setMeta(_kFirstSkip, null);
      await platform.deleteDownload().catchError((_) {});
      return null;
    }
    return latest;
  }

  /// Whether "Later" is still allowed: until 24 hours after the first skip.
  Future<bool> canSkip() async {
    final first = DateTime.tryParse(await repo.getMeta(_kFirstSkip) ?? '');
    return first == null || _now().difference(first) < skipGrace;
  }

  /// Records the first skip (later skips keep the original time).
  Future<void> skip() async {
    if (await repo.getMeta(_kFirstSkip) == null) {
      await repo.setMeta(_kFirstSkip, _now().toIso8601String());
    }
  }

  Future<String> installedVersion() => platform.installedVersion();

  Future<void> downloadAndInstall(
      Release r, void Function(double) onProgress) async {
    // Permission first, so a refusal doesn't waste a download.
    if (!await platform.canInstall() && !await platform.askToAllowInstall()) {
      throw InstallNotAllowed();
    }
    final String path;
    try {
      path = await platform.download(r.apkUrl, onProgress);
      if (r.sha256 != null && await platform.sha256(path) != r.sha256) {
        throw ChecksumMismatch();
      }
    } catch (_) {
      await platform.deleteDownload().catchError((_) {}); // never keep a bad file
      rethrow;
    }
    try {
      await platform.install(path);
    } catch (_) {
      throw InstallFailed();
    }
  }
}

/// How a version is shown: "3.0.0" → "3" (versions are whole numbers).
String shortVersion(String v) => v.replaceFirst(RegExp(r'(\.0)+$'), '');

/// Whether version [a] ("1.2.3") is newer than [b]. Missing parts count as 0;
/// anything after "+" or "-" is ignored.
bool isNewer(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[+-]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p > q;
  }
  return false;
}

/// The real one: GitHub's API over HTTPS, Android's installer via the
/// app's own channel.
class AndroidUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('upasthiti/storage');
  static const _timeout = Duration(seconds: 15);

  HttpClient _client() => HttpClient()
    ..connectionTimeout = _timeout
    ..userAgent = 'Upasthiti';

  @override
  Future<String> installedVersion() async =>
      (await _channel.invokeMethod<String>('appVersion'))!;

  @override
  Future<Release?> latestRelease() async {
    final client = _client();
    try {
      final req = await client
          .getUrl(Uri.parse(
              'https://api.github.com/repos/$releasesRepo/releases/latest'))
          .timeout(_timeout);
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(_timeout);
      final body = await res.transform(utf8.decoder).join().timeout(_timeout);
      if (res.statusCode == 404) return null; // nothing published yet
      if (res.statusCode != 200) {
        throw HttpException('GitHub answered ${res.statusCode}.');
      }
      return parseRelease(jsonDecode(body) as Map<String, dynamic>);
    } finally {
      client.close();
    }
  }

  @override
  Future<String> download(
      String url, void Function(double) onProgress) async {
    final file = await _apkFile();
    final client = _client();
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(_timeout);
      final res = await req.close().timeout(_timeout);
      if (res.statusCode != 200) {
        throw HttpException('Download failed (${res.statusCode}).');
      }
      final total = res.contentLength;
      var got = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in res.timeout(_timeout)) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress(got / total);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) {
        throw const HttpException('Download was cut off. Try again.');
      }
      return file.path;
    } finally {
      client.close();
    }
  }

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<bool> askToAllowInstall() async =>
      await _channel.invokeMethod<bool>('openInstallSettings') ?? false;

  @override
  Future<String> sha256(String path) async =>
      (await _channel.invokeMethod<String>('sha256', {'path': path}))!;

  @override
  Future<void> deleteDownload() async {
    final f = await _apkFile();
    if (await f.exists()) await f.delete();
  }

  Future<File> _apkFile() async =>
      File('${(await getTemporaryDirectory()).path}/upasthiti-update.apk');

  @override
  Future<void> install(String path) =>
      _channel.invokeMethod('installApk', {'path': path});
}

/// A GitHub release JSON → [Release], or null if it has no APK.
Release? parseRelease(Map<String, dynamic> json) {
  final tag = (json['tag_name'] as String? ?? '').replaceFirst(RegExp('^v'), '');
  final assets = (json['assets'] as List? ?? const []).cast<Map>();
  final apk = assets.where((a) => '${a['name']}'.endsWith('.apk')).firstOrNull;
  if (tag.isEmpty || apk == null) return null;
  return Release(
    version: tag,
    notes: (json['body'] as String? ?? '').trim(),
    apkUrl: apk['browser_download_url'] as String,
    sha256: RegExp(r'^sha256:([0-9a-f]{64})$')
        .firstMatch('${apk['digest']}'.toLowerCase())
        ?.group(1),
  );
}
