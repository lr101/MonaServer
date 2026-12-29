import 'dart:async';

import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/settings/presentation/settings.dart';
import 'package:buff_lisa/features/settings/presentation/state/notification_state.dart';
import 'package:buff_lisa/features/web_install/data/web_install_bridge.dart';
import 'package:buff_lisa/features/web_install/data/web_install_provider.dart';
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';
import 'package:buff_lisa/features/web_install/presentation/web_install_prompt_host.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/util/theme/service/theme_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('classifyWebInstallPlatform', () {
    test('detects Chromium browsers on desktop and Android', () {
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
          maxTouchPoints: 0,
        ),
        WebInstallPlatform.chromium,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36',
          maxTouchPoints: 5,
        ),
        WebInstallPlatform.chromium,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36 Edg/134.0.0.0',
          maxTouchPoints: 0,
        ),
        WebInstallPlatform.chromium,
      );
    });

    test('detects iOS Safari, iPadOS desktop-UA Safari, and third-party iOS browsers', () {
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1',
          maxTouchPoints: 5,
        ),
        WebInstallPlatform.iosSafari,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15',
          maxTouchPoints: 5,
        ),
        WebInstallPlatform.iosSafari,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/134.0.0.0 Mobile/15E148 Safari/604.1',
          maxTouchPoints: 5,
        ),
        WebInstallPlatform.iosBrowser,
      );
    });

    test('detects macOS Safari, Firefox Android, and generic browsers', () {
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15',
          maxTouchPoints: 0,
        ),
        WebInstallPlatform.macSafari,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (Android 15; Mobile; rv:136.0) Gecko/136.0 Firefox/136.0',
          maxTouchPoints: 5,
        ),
        WebInstallPlatform.firefoxAndroid,
      );
      expect(
        classifyWebInstallPlatform(
          userAgent: 'Mozilla/5.0 (X11; Linux x86_64; rv:136.0) Gecko/20100101 Firefox/136.0',
          maxTouchPoints: 0,
        ),
        WebInstallPlatform.otherWeb,
      );
    });
  });

  group('WebInstallController', () {
    test(
      'reacts to late beforeinstallprompt and appinstalled bridge events',
      () async {
        final bridge = _FakeWebInstallBridge(
          isWebPlatform: true,
          isStandalone: false,
          canPromptInstall: false,
          platform: WebInstallPlatform.chromium,
        );
        final now = DateTime(2026, 12, 21, 12);
        final container = ProviderContainer(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallClockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(container.dispose);

        expect(
          container.read(webInstallControllerProvider).shouldShowAutoPopup(now),
          isFalse,
        );
        expect(
          container.read(webInstallControllerProvider).isVisibleInSettings,
          isTrue,
        );

        bridge.canPromptInstall = true;
        bridge.emitChanged();
        await Future<void>.delayed(Duration.zero);

        expect(
          container.read(webInstallControllerProvider).canPromptNativeInstall,
          isTrue,
        );
        expect(
          container.read(webInstallControllerProvider).shouldShowAutoPopup(now),
          isTrue,
        );

        bridge.canPromptInstall = false;
        bridge.isStandalone = true;
        bridge.emitChanged();
        await Future<void>.delayed(Duration.zero);

        expect(
          container.read(webInstallControllerProvider).isInstalled,
          isTrue,
        );
        expect(
          container.read(webInstallControllerProvider).shouldShowAutoPopup(now),
          isFalse,
        );
      },
    );

    test('persists popup dismissal cooldown in SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: true,
        platform: WebInstallPlatform.chromium,
      );
      final start = DateTime(2026, 12, 21, 12);

      final firstContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          webInstallBridgeProvider.overrideWithValue(bridge),
          webInstallClockProvider.overrideWithValue(() => start),
        ],
      );
      addTearDown(firstContainer.dispose);

      expect(
        firstContainer
            .read(webInstallControllerProvider)
            .shouldShowAutoPopup(start),
        isTrue,
      );

      await firstContainer
          .read(webInstallControllerProvider.notifier)
          .dismissPopup();
      expect(
        firstContainer
            .read(webInstallControllerProvider)
            .shouldShowAutoPopup(start),
        isFalse,
      );

      final threeDaysLater = start.add(const Duration(days: 3));
      final secondContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          webInstallBridgeProvider.overrideWithValue(bridge),
          webInstallClockProvider.overrideWithValue(() => threeDaysLater),
        ],
      );
      addTearDown(secondContainer.dispose);
      expect(
        secondContainer
            .read(webInstallControllerProvider)
            .shouldShowAutoPopup(threeDaysLater),
        isFalse,
      );

      final afterCooldown = start.add(webInstallDismissCooldown);
      final thirdContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          webInstallBridgeProvider.overrideWithValue(bridge),
          webInstallClockProvider.overrideWithValue(() => afterCooldown),
        ],
      );
      addTearDown(thirdContainer.dispose);
      expect(
        thirdContainer
            .read(webInstallControllerProvider)
            .shouldShowAutoPopup(afterCooldown),
        isTrue,
      );
    });
  });

  group('WebInstallPromptHost', () {
    testWidgets('shows popup when eligible and installs on tap', (
      tester,
    ) async {
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: true,
        platform: WebInstallPlatform.chromium,
        nextOutcome: WebInstallOutcome.accepted,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallContextEligibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: MaterialTheme(ThemeData.light().textTheme).light(),
            home: const WebInstallPromptHost(
              child: Scaffold(body: Center(child: Text('Home content'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsOneWidget);
      expect(
        find.text(
          'Also available anytime in Profile → Settings → Browser app.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Install'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Install'));
      await tester.pumpAndSettle();

      expect(bridge.promptCalls, 1);
      expect(find.text('Install Stick-It'), findsNothing);
    });

    testWidgets(
      'positions popup below top HUD and clear of bottom controls on phone and desktop',
      (tester) async {
        final bridge = _FakeWebInstallBridge(
          isWebPlatform: true,
          isStandalone: false,
          canPromptInstall: true,
          platform: WebInstallPlatform.chromium,
        );

        Future<Rect> measurePopupAt(Size size) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                webInstallBridgeProvider.overrideWithValue(bridge),
                webInstallContextEligibleProvider.overrideWithValue(true),
              ],
              child: MaterialApp(
                theme: MaterialTheme(ThemeData.light().textTheme).light(),
                home: const WebInstallPromptHost(
                  child: Scaffold(body: SizedBox.expand()),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester.getRect(
            find.byKey(const ValueKey('web-install-popup-card')),
          );
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final phoneRect = await measurePopupAt(const Size(390, 844));
        expect(phoneRect.top, greaterThanOrEqualTo(84));
        expect(phoneRect.bottom, lessThan(844 - 220));

        final desktopRect = await measurePopupAt(const Size(1280, 800));
        expect(desktopRect.top, greaterThanOrEqualTo(88));
        expect(desktopRect.right, closeTo(1280 - 16, 1));
        expect(desktopRect.bottom, lessThan(800 - 200));
      },
    );

    testWidgets('dismisses popup when Not now is tapped', (tester) async {
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: true,
        platform: WebInstallPlatform.chromium,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallContextEligibleProvider.overrideWithValue(true),
          ],
          child: const MaterialApp(
            home: WebInstallPromptHost(
              child: Scaffold(body: Center(child: Text('Home content'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsNothing);
    });

    testWidgets('expands manual Safari instructions inside popup on iOS', (
      tester,
    ) async {
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: false,
        platform: WebInstallPlatform.iosSafari,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallContextEligibleProvider.overrideWithValue(true),
          ],
          child: const MaterialApp(
            home: WebInstallPromptHost(
              child: Scaffold(body: Center(child: Text('Home content'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('How to install'), findsOneWidget);
      await tester.tap(find.text('How to install'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Add to Home Screen'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsNothing);
    });

    testWidgets('only shows popup on /home route and hides on /settings', (
      tester,
    ) async {
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: true,
        platform: WebInstallPlatform.chromium,
      );
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const Scaffold(body: Text('Home route')),
          ),
          GoRoute(
            path: '/settings',
            builder: (_, _) => const Scaffold(body: Text('Settings route')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallContextEligibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, child) =>
                WebInstallPromptHost(router: router, child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsOneWidget);

      router.go('/settings');
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsNothing);

      router.go('/home');
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsOneWidget);
    });

    testWidgets('popup stays overflow-free on narrow screen at 2x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: false,
        canPromptInstall: true,
        platform: WebInstallPlatform.chromium,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            webInstallBridgeProvider.overrideWithValue(bridge),
            webInstallContextEligibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: MaterialTheme(ThemeData.dark().textTheme).dark(),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(2),
              ),
              child: WebInstallPromptHost(
                child: Scaffold(body: SizedBox.expand()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Install Stick-It'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Settings Browser app section', () {
    testWidgets('is hidden on non-web platforms', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            themeStateProvider.overrideWith(_TestThemeState.new),
            notificationStateProvider.overrideWith(_TestNotificationState.new),
            webInstallBridgeProvider.overrideWithValue(
              _FakeWebInstallBridge(
                isWebPlatform: false,
                isStandalone: false,
                canPromptInstall: false,
                platform: WebInstallPlatform.unsupported,
              ),
            ),
          ],
          child: const MaterialApp(home: Settings()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Browser app'), findsNothing);
      expect(find.text('Install Stick-It'), findsNothing);
    });

    testWidgets(
      'triggers native install from Settings and updates to installed',
      (tester) async {
        final bridge = _FakeWebInstallBridge(
          isWebPlatform: true,
          isStandalone: false,
          canPromptInstall: true,
          platform: WebInstallPlatform.chromium,
          nextOutcome: WebInstallOutcome.accepted,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              themeStateProvider.overrideWith(_TestThemeState.new),
              notificationStateProvider.overrideWith(
                _TestNotificationState.new,
              ),
              webInstallBridgeProvider.overrideWithValue(bridge),
            ],
            child: MaterialApp(
              theme: MaterialTheme(ThemeData.light().textTheme).light(),
              home: const Settings(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Browser app'), findsOneWidget);
        expect(find.text('Install Stick-It'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Install'));
        await tester.pumpAndSettle();

        expect(bridge.promptCalls, 1);
        expect(find.text('Installed as browser app'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Install'), findsNothing);
      },
    );

    testWidgets(
      'opens manual install instructions dialog in Settings when prompt unavailable',
      (tester) async {
        final bridge = _FakeWebInstallBridge(
          isWebPlatform: true,
          isStandalone: false,
          canPromptInstall: false,
          platform: WebInstallPlatform.iosSafari,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              themeStateProvider.overrideWith(_TestThemeState.new),
              notificationStateProvider.overrideWith(
                _TestNotificationState.new,
              ),
              webInstallBridgeProvider.overrideWithValue(bridge),
            ],
            child: const MaterialApp(home: Settings()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Browser app'), findsOneWidget);
        await tester.tap(find.text('Install Stick-It'));
        await tester.pumpAndSettle();

        expect(find.text('Add Stick-It to your Home Screen'), findsOneWidget);
        expect(find.textContaining('Add to Home Screen'), findsOneWidget);

        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        expect(find.text('Add Stick-It to your Home Screen'), findsNothing);
      },
    );

    testWidgets('renders installed state without install action in Settings', (
      tester,
    ) async {
      final bridge = _FakeWebInstallBridge(
        isWebPlatform: true,
        isStandalone: true,
        canPromptInstall: false,
        platform: WebInstallPlatform.chromium,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            themeStateProvider.overrideWith(_TestThemeState.new),
            notificationStateProvider.overrideWith(_TestNotificationState.new),
            webInstallBridgeProvider.overrideWithValue(bridge),
          ],
          child: const MaterialApp(home: Settings()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Browser app'), findsOneWidget);
      expect(find.text('Installed as browser app'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Install'), findsNothing);
    });
  });
}

class _FakeWebInstallBridge implements WebInstallBridge {
  _FakeWebInstallBridge({
    required this.isWebPlatform,
    required this.isStandalone,
    required this.canPromptInstall,
    required this.platform,
    this.nextOutcome = WebInstallOutcome.dismissed,
  });

  @override
  final bool isWebPlatform;

  @override
  bool isStandalone;

  @override
  bool canPromptInstall;

  @override
  final WebInstallPlatform platform;

  final WebInstallOutcome nextOutcome;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  int promptCalls = 0;

  void emitChanged() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Stream<void> get onStateChanged => _changes.stream;

  @override
  Future<WebInstallOutcome> promptInstall() async {
    promptCalls++;
    canPromptInstall = false;
    if (nextOutcome == WebInstallOutcome.accepted) {
      isStandalone = true;
    }
    emitChanged();
    return nextOutcome;
  }

  @override
  void dispose() {
    unawaited(_changes.close());
  }
}

class _TestThemeState extends ThemeState {
  @override
  ThemeMode build() => ThemeMode.light;
}

class _TestNotificationState extends NotificationState {
  @override
  Future<bool> build() async => false;
}
