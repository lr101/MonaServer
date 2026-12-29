import 'package:buff_lisa/app/lifecycle/app_link_lifecycle.dart';
import 'package:buff_lisa/app/lifecycle/sync_lifecycle.dart';
import 'package:buff_lisa/app/routing/app_router.dart';
import 'package:buff_lisa/app/update/app_update_guard.dart';
import 'package:buff_lisa/features/progression/presentation/xp_gain_banner.dart';
import 'package:buff_lisa/features/web_install/presentation/web_install_prompt_host.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/util/theme/service/theme_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  TextTheme? _cachedTextTheme;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(statusBarColor: Colors.transparent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    if (!identical(_cachedTextTheme, textTheme)) {
      final theme = MaterialTheme(textTheme);
      _cachedTextTheme = textTheme;
      _cachedLightTheme = theme.light();
      _cachedDarkTheme = theme.dark();
    }
    final router = ref.watch(routerProvider);
    return AppLinkLifecycle(
      child: AppSyncLifecycle(
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          title: 'Mona App',
          themeMode: ref.watch(themeStateProvider),
          darkTheme: _cachedDarkTheme,
          theme: _cachedLightTheme,
          routerConfig: router,
          builder: (context, child) {
            final content = WebInstallPromptHost(
              router: router,
              child: XpGainBannerHost(child: child!),
            );
            // External: flutter_map, select_dialog and webview_flutter still read the framework's Material theme.
            // ignore: deprecated_member_use
            return MaterialUiCompatibilityBridge(
              child: AppUpdateGuard(child: content),
            );
          },
        ),
      ),
    );
  }
}
