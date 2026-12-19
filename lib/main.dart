import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'app.dart';
import 'data/repository.dart';
import 'services/backup.dart';
import 'services/updater.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo =
      await Repository.open(p.join(await getDatabasesPath(), 'upasthiti.db'));
  final backup = BackupService(repo: repo, folder: AndroidBackupFolder());
  await backup.init();
  final updates =
      UpdateService(repo: repo, platform: AndroidUpdatePlatform());
  runApp(UpasthitiApp(repo: repo, backup: backup, updates: updates));
}
