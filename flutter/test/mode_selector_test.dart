import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/widgets/group_selector/presentation/mode_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/finders.dart';

void main() {
  testWidgets('map scope shows labels and lets users change scope', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: ModeSelector())),
        ),
      ),
    );
    expect(findTooltip('Groups'), findsOneWidget);
    expect(findTooltip('Personal'), findsOneWidget);
    await tester.tap(findTooltip('Personal'));
    await tester.pumpAndSettle();
    expect(preferences.getString('viewState'), 'personal');
  });
  testWidgets('scope options fit a narrow phone with larger text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(320, 700),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: MapScopeControls(groupHint: Text('Join a Group')),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
