import 'dart:async';

import 'package:buff_lisa/core/session/session_status.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/progression/data/xp_gain_provider.dart';
import 'package:buff_lisa/features/web_install/data/web_install_provider.dart';
import 'package:buff_lisa/features/web_install/presentation/web_install_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const double _phoneTopHudOffset = 84;
const double _wideTopHudOffset = 88;

/// Whether the current app context allows showing the automatic web-install
/// popup (signed in, not on the Camera tab, and no XP reward notice active).
///
/// Overridable in widget tests.
final webInstallContextEligibleProvider = Provider<bool>((ref) {
  final isSignedIn = ref.watch(
    globalDataServiceProvider.select(
      (data) => data.sessionStatus == SessionStatus.signedIn,
    ),
  );
  if (!isSignedIn) return false;
  final selectedTab = ref.watch(navigationStateProvider);
  if (selectedTab == 1) return false;
  final xpGains = ref.watch(xpGainsProvider);
  if (xpGains.isNotEmpty) return false;
  return true;
});

/// Floating overlay host that offers to install Stick-It as a browser app when
/// running on the web in a browser tab and eligible to prompt.
class WebInstallPromptHost extends ConsumerStatefulWidget {
  const WebInstallPromptHost({
    super.key,
    required this.child,
    this.router,
  });

  final Widget child;
  final GoRouter? router;

  @override
  ConsumerState<WebInstallPromptHost> createState() =>
      _WebInstallPromptHostState();
}

class _WebInstallPromptHostState extends ConsumerState<WebInstallPromptHost> {
  GoRouter? _listenedRouter;
  bool _isHomeRoute = true;

  @override
  void initState() {
    super.initState();
    _attachRouter(widget.router);
  }

  @override
  void didUpdateWidget(covariant WebInstallPromptHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router != widget.router) {
      _detachRouter();
      _attachRouter(widget.router);
    }
  }

  void _attachRouter(GoRouter? router) {
    if (router == null) {
      _isHomeRoute = true;
      return;
    }
    _listenedRouter = router;
    _isHomeRoute = _readIsHome(router);
    router.routerDelegate.addListener(_onRouterChanged);
  }

  void _detachRouter() {
    _listenedRouter?.routerDelegate.removeListener(_onRouterChanged);
    _listenedRouter = null;
  }

  bool _readIsHome(GoRouter router) {
    final config = router.routerDelegate.currentConfiguration;
    if (config.isEmpty) return false;
    return config.uri.path == '/home';
  }

  void _onRouterChanged() {
    final router = _listenedRouter;
    if (router == null || !mounted) return;
    final next = _readIsHome(router);
    if (next == _isHomeRoute) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isHomeRoute != next) {
          setState(() => _isHomeRoute = next);
        }
      });
    } else {
      setState(() => _isHomeRoute = next);
    }
  }

  @override
  void dispose() {
    _detachRouter();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final installState = ref.watch(webInstallControllerProvider);
    final now = ref.watch(webInstallClockProvider)();
    final contextEligible = ref.watch(webInstallContextEligibleProvider);
    final showPopup =
        contextEligible &&
        _isHomeRoute &&
        installState.shouldShowAutoPopup(now);

    final mediaSize = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    final isWide = mediaSize.width >= 600;
    final topOffset =
        safePadding.top + (isWide ? _wideTopHudOffset : _phoneTopHudOffset);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showPopup)
          Positioned(
            top: topOffset,
            left: safePadding.left + 16,
            right: safePadding.right + 16,
            child: Align(
              alignment: isWide ? Alignment.topRight : Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: isWide ? 380 : 420,
                  maxHeight: (mediaSize.height -
                          topOffset -
                          safePadding.bottom -
                          (isWide ? 24 : 120))
                      .clamp(180.0, double.infinity),
                ),
                child: SingleChildScrollView(
                  child: AnimatedSwitcher(
                    duration: duration,
                    child: WebInstallPopupCard(
                      key: const ValueKey('web-install-popup-card'),
                      state: installState,
                      onInstall: () => ref
                          .read(webInstallControllerProvider.notifier)
                          .requestInstall(dismissPopupOnCancel: true),
                      onDismiss: () => unawaited(
                        ref
                            .read(webInstallControllerProvider.notifier)
                            .dismissPopup(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
