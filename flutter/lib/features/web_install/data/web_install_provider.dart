import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/web_install/data/web_install_bridge.dart';
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Duration webInstallDismissCooldown = Duration(days: 14);
const String webInstallDismissedUntilKey =
    'web_install_popup_dismissed_until_ms';

final webInstallBridgeProvider = Provider<WebInstallBridge>((ref) {
  final bridge = createWebInstallBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

final webInstallClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final webInstallPreferencesProvider = Provider<SharedPreferences?>((ref) {
  try {
    return ref.watch(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
    return null;
  }
});

final webInstallControllerProvider =
    NotifierProvider<WebInstallController, WebInstallState>(
      WebInstallController.new,
    );

class WebInstallController extends Notifier<WebInstallState> {
  StreamSubscription<void>? _subscription;

  @override
  WebInstallState build() {
    final bridge = ref.watch(webInstallBridgeProvider);
    final prefs = ref.watch(webInstallPreferencesProvider);
    _subscription?.cancel();
    _subscription = bridge.onStateChanged.listen((_) => _syncFromBridge());
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
      _subscription = null;
    });

    if (!bridge.isWebPlatform) {
      return const WebInstallState.unsupported();
    }

    final dismissedUntilMs = prefs?.getInt(webInstallDismissedUntilKey);
    final dismissedUntil = dismissedUntilMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(dismissedUntilMs);

    return WebInstallState(
      isWebPlatform: true,
      isInstalled: bridge.isStandalone,
      canPromptNativeInstall: bridge.canPromptInstall && !bridge.isStandalone,
      platform: bridge.platform,
      dismissedUntil: dismissedUntil,
    );
  }

  void _syncFromBridge() {
    final bridge = ref.read(webInstallBridgeProvider);
    if (!bridge.isWebPlatform) return;
    final installed = bridge.isStandalone;
    state = state.copyWith(
      isInstalled: installed,
      canPromptNativeInstall: bridge.canPromptInstall && !installed,
      platform: bridge.platform,
    );
  }

  Future<WebInstallOutcome> requestInstall({
    bool dismissPopupOnCancel = false,
  }) async {
    if (state.isPrompting || !state.canPromptNativeInstall) {
      return WebInstallOutcome.unavailable;
    }
    final bridge = ref.read(webInstallBridgeProvider);
    state = state.copyWith(isPrompting: true);
    try {
      final outcome = await bridge.promptInstall();
      final installed =
          outcome == WebInstallOutcome.accepted || bridge.isStandalone;
      state = state.copyWith(
        isPrompting: false,
        isInstalled: installed,
        canPromptNativeInstall: bridge.canPromptInstall && !installed,
      );
      if (outcome == WebInstallOutcome.dismissed && dismissPopupOnCancel) {
        await dismissPopup();
      }
      return outcome;
    } catch (error, stack) {
      reportFailure(FailureSite.preferences, error, stack);
      state = state.copyWith(
        isPrompting: false,
        isInstalled: bridge.isStandalone,
        canPromptNativeInstall: bridge.canPromptInstall && !bridge.isStandalone,
      );
      return WebInstallOutcome.unavailable;
    }
  }

  Future<void> dismissPopup() async {
    final now = ref.read(webInstallClockProvider)();
    final until = now.add(webInstallDismissCooldown);
    state = state.copyWith(dismissedInSession: true, dismissedUntil: until);
    final prefs = ref.read(webInstallPreferencesProvider);
    if (prefs != null) {
      await prefs.setInt(
        webInstallDismissedUntilKey,
        until.millisecondsSinceEpoch,
      );
    }
  }
}
