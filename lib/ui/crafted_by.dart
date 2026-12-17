import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../data/sample_data.dart';
import 'common.dart';

/// Samyak's site: tapping his name in the mark opens it.
const String craftedBySiteUrl = 'https://samyak1409.github.io';

/// The toast after seven taps on an empty app.
const String kSampleDataMessage = 'Sample data added: 4 classes + 1 archived';

/// "CRAFTED WITH ♥ BY SAMYAK": the maker's mark pinned at the foot of every
/// full screen, the same widget and behaviour as in Samyak's alarm apps
/// (Arunoday / Nivaat, `packages/core/lib/src/crafted_by.dart`):
///
/// - Small spaced capitals (label style, 10 pt). The heart is the Material
///   `favorite` icon in the app's accent, not a heart character: Android
///   turns a text heart into the red colour emoji.
/// - **Tapping SAMYAK opens samyak1409.github.io**, but only after
///   [linkDelay], and only if it was a lone tap: SAMYAK is the widest target,
///   so it is where a thumb going for the seven taps lands, and any further
///   tap inside the window cancels the visit and counts towards the seven.
///   A run that stalls short of seven opens nothing.
/// - **Seven taps anywhere on the padded footer**, each within [tapGap] of
///   the last, trigger the hidden action. A longer pause starts over.
///
/// **The one difference** (Samyak, 2026-12-17): where the alarm apps toggle
/// developer settings, here the seven taps **load realistic sample data**
/// (see `sample_data.dart`) — but only when the app has **no classes at
/// all**, a backup folder is chosen and that folder holds **no backup files**
/// (any `upasthiti-backup-…` file, damaged or not, or a folder that can't be
/// read, counts as "has backups"); then a toast centred on the mark says so.
/// Otherwise the taps do nothing, so real data and backups can never be
/// touched.
class CraftedBy extends StatefulWidget {
  const CraftedBy({super.key, this.openSite});

  /// Test seam; defaults to opening [craftedBySiteUrl] in the browser.
  final Future<void> Function()? openSite;

  /// How long a run of taps may pause before it is forgotten. One second:
  /// deliberate taps land 150–300 ms apart, and any longer only gives stray
  /// taps more room to add up to seven.
  static const Duration tapGap = Duration(seconds: 1);

  /// Taps that trigger the hidden action (Android's own number for its
  /// developer options: enough that nobody gets there by accident).
  static const int tapsToTrigger = 7;

  /// A tap on SAMYAK waits this long before the site opens: one run window
  /// plus a millisecond, since a tap at exactly the gap still continues the
  /// run (see [TapRun.tap]).
  static final Duration linkDelay = tapGap + const Duration(milliseconds: 1);

  @override
  State<CraftedBy> createState() => _CraftedByState();
}

class _CraftedByState extends State<CraftedBy> {
  late final TapGestureRecognizer _onName = TapGestureRecognizer()
    ..onTap = () => _tapMark(onName: true);

  final TapRun _taps = TapRun();

  /// A tap on SAMYAK that has not opened the site yet (see `linkDelay`).
  Timer? _pendingSite;

  /// On the mark's own line, so its middle can be measured for the toast.
  final GlobalKey _markLine = GlobalKey();

  double get _markCenterY {
    final box = _markLine.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero)).dy;
  }

  void _tapMark({bool onName = false}) {
    // Any tap on the mark answers a waiting one: it is all one run.
    _pendingSite?.cancel();
    _pendingSite = null;
    if (!_taps.tap(DateTime.now())) {
      // Only the FIRST tap of a run is a link tap; past one, they are going
      // for the seven, and the site is not what they asked for.
      if (onName && _taps.taps == 1) {
        _pendingSite = Timer(CraftedBy.linkDelay, _openSite);
      }
      return;
    }
    unawaited(_seed());
  }

  Future<void> _seed() async {
    final scope = AppScope.of(context);
    // Never before a working backup folder is chosen (e.g. on the setup
    // screen): the app would then have data, skip offering the folder's real
    // backup, and its automatic backup would overwrite that day's real file.
    final status = scope.backup.status.value;
    if (status.needsFolder) return;
    // Nor into a folder holding ANY backup file, readable or not (or one
    // that can't be listed): sample data would replace that day's file.
    if (await scope.backup.hasBackupFiles(status.folderUri!)) return;
    if (!mounted) return;
    final centerY = _markCenterY;
    final accent = Theme.of(context).colorScheme.primary;
    final bool added;
    try {
      added = await seedSampleDataIfEmpty(scope.repo);
    } catch (e) {
      if (mounted) {
        await showError(context, errorText(e), title: 'Could not add sample data');
      }
      return;
    }
    if (!added || !mounted) return; // data already there: do nothing
    showAppToast(context, kSampleDataMessage,
        accent: accent, centerY: centerY);
  }

  void _openSite() => unawaited((widget.openSite ?? _launch)());

  static Future<void> _launch() async {
    try {
      await launchUrl(Uri.parse(craftedBySiteUrl),
          mode: LaunchMode.externalApplication);
    } on Exception {
      // No browser / launcher refused: the mark is decoration, stay quiet.
    }
  }

  @override
  void dispose() {
    _pendingSite?.cancel();
    _onName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final label = t.textTheme.labelSmall!.copyWith(
      fontSize: 10,
      letterSpacing: 1.2,
      color: t.colorScheme.onSurfaceVariant,
    );
    return SafeArea(
      top: false,
      child: GestureDetector(
        // The whole padded footer counts, not just the 11 px heart. SAMYAK
        // still wins its own taps (its recognizer is deeper), which is why it
        // calls [_tapMark] itself: the run has to count them too.
        behavior: HitTestBehavior.opaque,
        onTap: _tapMark,
        child: Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          // heightFactor 1: only as tall as its line. As a Scaffold's bottom
          // bar it is offered the whole screen, and a plain Center would take
          // all of it, leaving the page body no height at all.
          child: Center(
            heightFactor: 1,
            child: Text.rich(
              key: _markLine,
              TextSpan(
                children: [
                  const TextSpan(text: 'CRAFTED WITH '),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(Icons.favorite,
                        size: 11, color: t.colorScheme.primary),
                  ),
                  const TextSpan(text: ' BY '),
                  TextSpan(text: 'SAMYAK', recognizer: _onName),
                ],
              ),
              style: label,
            ),
          ),
        ),
      ),
    );
  }
}

/// Counts one run of taps towards [CraftedBy.tapsToTrigger]. Pure and
/// time-injected so it can be tested without a real clock: a run that pauses
/// longer than [CraftedBy.tapGap] starts over, and every seventh tap of a run
/// triggers. The count is not reset on trigger, so the eighth tap of a run
/// is not mistaken for a lone (link) tap.
class TapRun {
  int _taps = 0;
  DateTime? _last;

  /// How many taps the current run stands at (1 on the tap that opens one).
  int get taps => _taps;

  /// Records a tap at [now]; true when it completes a run of seven. A gap of
  /// exactly [CraftedBy.tapGap] still continues the run.
  bool tap(DateTime now) {
    final last = _last;
    _taps = last == null || now.difference(last) > CraftedBy.tapGap
        ? 1
        : _taps + 1;
    _last = now;
    return _taps % CraftedBy.tapsToTrigger == 0;
  }
}

/// How long a toast stays: as long as its message takes to read, one second
/// per ten characters (the alarm apps' rule).
Duration toastHold(String message) =>
    Duration(milliseconds: message.length * 100);

OverlayEntry? _current;

/// A small pill in [accent] centred on [centerY] (screen y), sized to its
/// text, letting touches through so further taps still reach what is under
/// it. One at a time: a new one replaces the old. The alarm apps' toast.
void showAppToast(BuildContext context, String message,
    {required Color accent, required double centerY}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  if (_current?.mounted ?? false) _current!.remove();
  _current = null;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _ToastPill(
      message: message,
      accent: accent,
      centerY: centerY,
      onFinished: () {
        if (!identical(_current, entry)) return;
        entry.remove();
        _current = null;
      },
    ),
  );
  _current = entry;
  overlay.insert(entry);
}

class _ToastPill extends StatefulWidget {
  const _ToastPill({
    required this.message,
    required this.accent,
    required this.centerY,
    required this.onFinished,
  });

  final String message;
  final Color accent;
  final double centerY;
  final VoidCallback onFinished;

  @override
  State<_ToastPill> createState() => _ToastPillState();
}

class _ToastPillState extends State<_ToastPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 160));
  Timer? _hold;

  @override
  void initState() {
    super.initState();
    _fade.forward();
    _hold = Timer(toastHold(widget.message), _leave);
  }

  Future<void> _leave() async {
    try {
      await _fade.reverse();
    } on TickerCanceled {
      return;
    }
    if (mounted) widget.onFinished();
  }

  @override
  void dispose() {
    _hold?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Positioned(
      left: 24,
      right: 24,
      top: widget.centerY,
      child: IgnorePointer(
        child: FractionalTranslation(
          translation: const Offset(0, -0.5),
          child: FadeTransition(
            opacity: _fade,
            child: Align(
              heightFactor: 1,
              child: Material(
                color: t.colorScheme.surfaceContainerHigh,
                shape: const StadiumBorder(),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: t.textTheme.bodyMedium
                        ?.copyWith(color: widget.accent),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
