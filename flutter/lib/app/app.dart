import 'package:buff_lisa/app/lifecycle/app_link_lifecycle.dart';
import 'package:buff_lisa/app/lifecycle/sync_lifecycle.dart';
import 'package:buff_lisa/app/play_store_update_guard.dart';
import 'package:buff_lisa/app/routing/app_router.dart';
import 'package:buff_lisa/features/progression/presentation/xp_gain_banner.dart';
import 'package:buff_lisa/features/web_install/presentation/web_install_prompt_host.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/util/theme/service/theme_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(statusBarColor: Colors.transparent),
    );
    final theme = MaterialTheme(Theme.of(context).textTheme);
    final router = ref.watch(routerProvider);
    return AppLinkLifecycle(
      child: AppSyncLifecycle(
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          title: 'Mona App',
          themeMode: ref.watch(themeStateProvider),
          darkTheme: theme.dark(),
          theme: theme.light(),
          routerConfig: router,
          builder: (context, child) {
            final content = WebInstallPromptHost(
              router: router,
              child: XpGainBannerHost(child: child!),
            );
            // Most dependencies (flutter_map, flutter_login, select_dialog,
            // webview_flutter, ...) still build on the framework's Material
            // library. The bridge maps this app's material_ui theme and
            // localizations onto it. Flutter ships it pre-deprecated as a
            // temporary utility; remove it once those packages migrate.
            // ignore: deprecated_member_use
            return MaterialUiCompatibilityBridge(
              child: PlayStoreUpdateGuard(child: content),
            );
          },
        ),
      ),
    );
  }
}
