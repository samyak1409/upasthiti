import 'package:flutter/material.dart';

import 'data/repository.dart';
import 'services/backup.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

/// Gives every screen access to the repository and backup service.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.repo,
    required this.backup,
    required super.child,
  });

  final Repository repo;
  final BackupService backup;

  static AppScope of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      repo != oldWidget.repo || backup != oldWidget.backup;
}

class UpasthitiApp extends StatefulWidget {
  const UpasthitiApp({super.key, required this.repo, required this.backup});

  final Repository repo;
  final BackupService backup;

  @override
  State<UpasthitiApp> createState() => _UpasthitiAppState();
}

class _UpasthitiAppState extends State<UpasthitiApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Don't let a pending automatic backup wait if the app is leaving.
    _lifecycle = AppLifecycleListener(
      onPause: widget.backup.flush,
      onHide: widget.backup.flush,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      repo: widget.repo,
      backup: widget.backup,
      child: MaterialApp(
        title: 'Upasthiti',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const HomeScreen(),
      ),
    );
  }
}
