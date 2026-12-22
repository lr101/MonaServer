import 'dart:async';

import 'package:buff_lisa/app/update/app_update_source.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a blocking popup above every route when a newer release is available.
///
/// The popup is an overlay instead of a dialog route, so startup redirects and
/// other navigation cannot remove it.
class AppUpdateGuard extends StatefulWidget {
  const AppUpdateGuard({
    required this.child,
    this.createSource = createAppUpdateSource,
    this.now = DateTime.now,
    super.key,
  });

  /// Minimum time between checks when the app returns to the foreground.
  static const checkInterval = Duration(hours: 1);

  /// How long "Later" silences the popup.
  static const snooze = Duration(hours: 4);

  final Widget child;
  final AppUpdateSource? Function() createSource;
  final DateTime Function() now;

  @override
  State<AppUpdateGuard> createState() => _AppUpdateGuardState();
}

class _AppUpdateGuardState extends State<AppUpdateGuard>
    with WidgetsBindingObserver {
  AppUpdateSource? _source;
  StreamSubscription<void>? _subscription;
  DateTime? _nextCheck;
  DateTime? _snoozedUntil;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final source = _source = widget.createSource();
    if (source == null) return;
    WidgetsBinding.instance.addObserver(this);
    _subscription = source.onAvailable.listen((_) => _offer());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  bool _isBefore(DateTime? limit) =>
      limit != null && widget.now().isBefore(limit);

  void _check() {
    if (!mounted || _visible) return;
    if (_isBefore(_nextCheck) || _isBefore(_snoozedUntil)) return;
    _nextCheck = widget.now().add(AppUpdateGuard.checkInterval);
    unawaited(_source!.check());
  }

  void _offer() {
    if (!mounted || _visible || _isBefore(_snoozedUntil)) return;
    setState(() => _visible = true);
  }

  void _close() {
    _snoozedUntil = widget.now().add(AppUpdateGuard.snooze);
    setState(() => _visible = false);
  }

  void _apply() {
    // Also snoozes, so cancelling Play's own screen does not prompt again.
    _close();
    unawaited(_source!.apply());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  // Registered before the router's observer, so Back closes the popup first.
  @override
  Future<bool> didPopRoute() async {
    if (!_visible) return false;
    _close();
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (source == null) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: _visible, child: widget.child),
        if (_visible) ...[
          const ModalBarrier(dismissible: false, color: Colors.black54),
          FocusScope(
            autofocus: true,
            child: AlertDialog(
              scrollable: true,
              title: const Text('Update available'),
              content: Text(source.message),
              actions: [
                TextButton(onPressed: _close, child: const Text('Later')),
                FilledButton(
                  autofocus: true,
                  onPressed: _apply,
                  child: Text(source.actionLabel),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
