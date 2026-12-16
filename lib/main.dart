import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'app.dart';
import 'data/repository.dart';
import 'services/backup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo =
      await Repository.open(p.join(await getDatabasesPath(), 'upasthiti.db'));
  final docs = await getApplicationDocumentsDirectory();
  final backup = BackupService(
    repo: repo,
    folder: AndroidBackupFolder(),
    localDir: Directory(p.join(docs.path, 'backups')),
  );
  await backup.init();
  runApp(UpasthitiApp(repo: repo, backup: backup));
}
