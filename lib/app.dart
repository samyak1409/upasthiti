import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'data/repository.dart';
import 'services/backup.dart';
import 'services/updater.dart';
import 'ui/home_screen.dart';
import 'ui/setup_screen.dart';
import 'ui/theme.dart';

/// How much larger than Android's default size all text in the app is.
const double appTextScale = 1.25;


/// Gives every screen access to the repository and backup service.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.repo,
    required this.backup,
    this.updates,
    required super.child,
  });

  final Repository repo;
  final BackupService backup;

  /// Null in tests: no update checks.
  final UpdateService? updates;

  static AppScope of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      repo != oldWidget.repo || backup != oldWidget.backup;
}

class UpasthitiApp extends StatefulWidget {
  const UpasthitiApp(
      {super.key, required this.repo, required this.backup, this.updates});

  final Repository repo;
  final BackupService backup;
  final UpdateService? updates;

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
    // Backups are written when the app leaves the screen (if anything
    // changed): home button, switching apps, locking the phone.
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
      updates: widget.updates,
      child: MaterialApp(
        title: 'Upasthiti',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        scaffoldMessengerKey: _messenger,
        navigatorObservers: [_clearMessages],
        home: const HomeScreen(),
        builder: (context, child) {
          // All text a bit larger than Android's default, on top of the
          // phone's own font-size setting (which is still respected).
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              textScaler: _ExtraScale(mq.textScaler, appTextScale),
            ),
            // Without a working backup folder the app cannot be used.
            child: ValueListenableBuilder<BackupStatus>(
              valueListenable: widget.backup.status,
              builder: (context, s, _) => s.needsFolder
                  // Own Navigator: the setup screen shows dialogs (restore).
                  ? Navigator(
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => SetupScreen(backup: widget.backup)),
                    )
                  : child!,
            ),
          );
        },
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

/// The phone's own text scaling (including Android's non-linear scaling of
/// large fonts), then [factor] on top.
class _ExtraScale extends TextScaler {
  const _ExtraScale(this.base, this.factor);
  final TextScaler base;
  final double factor;

  /// Never larger than Android's own largest setting (2x): at extreme phone
  /// font sizes the extra boost shrinks rather than overflowing screens.
  /// Never smaller than the phone's own size either.
  static const double maxTotal = 2.0;

  @override
  double scale(double fontSize) {
    final phone = base.scale(fontSize);
    return math.max(phone, math.min(phone * factor, fontSize * maxTotal));
  }

  @override
  double get textScaleFactor => scale(14) / 14; // same cap as scale()

  @override
  bool operator ==(Object other) =>
      other is _ExtraScale && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
