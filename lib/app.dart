import 'package:flutter/material.dart';

import 'data/repository.dart';
import 'services/backup.dart';
import 'ui/home_screen.dart';
import 'ui/setup_screen.dart';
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
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final _clearMessages = _ClearMessagesOnNavigation(_messenger);

  @override
  void initState() {
    super.initState();
    // Don't let a pending automatic backup wait if the app is leaving.
    _lifecycle = AppLifecycleListener(
      onPause: widget.backup.flush,
      onHide: widget.backup.flush,
      // The folder may have been deleted while the app was in the background.
      onResume: widget.backup.recheckFolder,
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
        scaffoldMessengerKey: _messenger,
        navigatorObservers: [_clearMessages],
        home: const HomeScreen(),
        // Without a working backup folder the app cannot be used.
        builder: (context, child) => ValueListenableBuilder<BackupStatus>(
          valueListenable: widget.backup.status,
          builder: (context, s, _) => s.needsFolder
              // Own Navigator: the setup screen shows dialogs (restore).
              ? Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => SetupScreen(backup: widget.backup)),
                )
              : child!,
        ),
      ),
    );
  }
}

/// Messages (and their Undo buttons) belong to the screen that showed them,
/// so they are cleared whenever the user moves to another screen.
class _ClearMessagesOnNavigation extends NavigatorObserver {
  _ClearMessagesOnNavigation(this.messenger);

  final GlobalKey<ScaffoldMessengerState> messenger;

  void _clear() => messenger.currentState?.hideCurrentSnackBar();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _clear();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _clear();
  }
}
