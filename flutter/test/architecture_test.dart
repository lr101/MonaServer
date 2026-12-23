import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/architecture_rules.dart';

const _generatedApiLegacyPaths = {
  'lib/features/achievement/presentation/user_achievements_tab.dart',
  'lib/features/camera/presentation/image_upload.dart',
  'lib/features/group_overview/presentation/group_pin_settings.dart',
  'lib/features/group_search/presentation/group_search.dart',
  'lib/features/map_home/presentation/ranking_panel.dart',
  'lib/features/map_home/presentation/selected_pin_card.dart',
  'lib/features/pin/presentation/pin_photo_carousel.dart',
  'lib/features/pin/presentation/pin_photo_history.dart',
  'lib/features/pin/presentation/view_image.dart',
  'lib/features/progression/presentation/group_achievements_card.dart',
  'lib/features/settings/presentation/sub_widgets/change_profile.dart',
  'lib/widgets/custom_feed/presentation/feed_card_image.dart',
  'lib/widgets/custom_feed/presentation/feed_map.dart',
  'lib/widgets/custom_feed/presentation/like_buttons.dart',
  'lib/widgets/group_selector/presentation/map_top_bar.dart',
  'lib/widgets/tiles/presentation/group_ranking_tile.dart',
  'lib/widgets/tiles/presentation/user_ranking_tile.dart',
};

Map<String, String> _librarySources() => {
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      file.path: file.readAsStringSync(),
};

void main() {
  test('generated API types stay in data folders', () {
    expect(
      generatedApiViolations(
        _librarySources(),
        legacyPaths: _generatedApiLegacyPaths,
      ),
      isEmpty,
    );
  });

  test('generated API guard rejects new uses and stale legacy entries', () {
    for (final directive in [
      "import 'package:openapi/api.dart';",
      "import 'package:openapi/api.dart' as api show ReportDto;",
      "export 'package:openapi/api.dart';",
      "import 'model.dart' if (dart.library.io) 'package:openapi/api.dart';",
    ]) {
      const path = 'lib/widgets/report_issue/report_issue_submission.dart';
      final exported = [
        if (directive.startsWith('export')) contains('exports package:openapi'),
      ];
      expect(generatedApiViolations({path: directive}, legacyPaths: const {}), [
        ...exported,
        allOf(contains(path), contains('data folder')),
      ]);
      expect(
        generatedApiViolations({path: directive}, legacyPaths: const {path}),
        exported,
      );
      expect(
        generatedApiViolations({
          'lib/data/service/a.dart': directive,
          'lib/widgets/report_issue/data/a.dart': directive,
        }, legacyPaths: const {}),
        [...exported, ...exported],
      );
    }
    for (final sources in [
      <String, String>{},
      {'lib/a.dart': "// import 'package:openapi/api.dart';"},
    ]) {
      expect(
        generatedApiViolations(sources, legacyPaths: const {'lib/a.dart'}),
        [allOf(contains('lib/a.dart'), contains('Remove it'))],
      );
    }
  });

  test('failures are handled, propagated or reported', () {
    expect([
      for (final MapEntry(key: path, value: source)
          in _librarySources().entries)
        if (!path.endsWith('.g.dart')) ...silentCatchViolations(path, source),
    ], isEmpty);
  });

  for (final (name, body) in [
    ('empty catch', 'try { a(); } catch (_) {}'),
    ('continuing catch', 'for (;;) { try { a(); } catch (_) { continue; } }'),
    ('breaking catch', 'for (;;) { try { a(); } catch (_) { break; } }'),
    ('ignored future', 'save().ignore();'),
    ('zone handler', 'runZonedGuarded(a, (_, _) {});'),
    ('typed catch', 'try { a(); } on StateError catch (error) {}'),
    ('catch without a variable', 'try { a(); } on StateError {}'),
    ('multiline catch', 'try { a(); } catch (\n error,\n stack\n) {\n\n}'),
    ('comment-only catch', 'try { a(); } catch (_) {\n// not needed\n}'),
    ('semicolon-only catch', 'try { a(); } catch (_) { ; }'),
    (
      'exception without a reason',
      'try { a(); } catch (_) {\n// ignore: silent_catch\n}',
    ),
    (
      'exception outside the block',
      '// ignore: silent_catch, reason\ntry { a(); } catch (_) {}',
    ),
    ('catchError', 'f.catchError((Object _) {});'),
    (
      'async catchError with a test',
      'f.catchError((_) async {}, test: (_) => true);',
    ),
    ('cascaded catchError', 'f..catchError((_) {});'),
    ('handleError', 's.handleError((_) {});'),
    ('then onError', 'f.then((_) {}, onError: (Object _, StackTrace _) {});'),
    ('listen onError', 's.listen(a, onError: (_) { /* later */ });'),
    ('constructor onError', 'ImageStreamListener(a, onError: (_, _) {});'),
    ('assigned onError', 'FlutterError.onError = (_) {};'),
    ('typed onError extension', 'f.onError<Exception>((e, s) {});'),
    ('return-only catch', 'try { a(); } catch (_) { return; }'),
    ('null-returning catch', 'try { a(); } on StateError { return null; }'),
    ('null-returning catchError', 'f.catchError((_) { return null; });'),
    ('null expression', 'f.catchError((_) => null);'),
    ('null onError expression', 'f.then(b, onError: (_, _) => null);'),
    ('nested catch', 'try { a(); } catch (_) { try { b(); } catch (_) {} }'),
    ('catch in a closure', 'f.then((_) { try { a(); } catch (_) {} });'),
  ]) {
    test('guard rejects a silent failure: $name', () {
      expect(silentCatchViolations('lib/a.dart', 'void t() {\n$body\n}'), [
        allOf(startsWith('lib/a.dart:'), contains('reportFailure')),
      ]);
    });
  }

  test('only the failure reporter writes to the console', () {
    expect([
      for (final MapEntry(key: path, value: source)
          in _librarySources().entries)
        ...consoleOutputViolations(path, source),
    ], isEmpty);
  });

  for (final source in [
    r"void t() { print('image $id'); }",
    r"void t() { debugPrint('image $id'); }",
    'void t() { if (kDebugMode) print(error); }',
    'void t() { debugPrintStack(); }',
    'final write = debugPrint;',
    "import 'dart:developer' as developer;",
    "import 'package:logger/logger.dart';",
    "export 'dart:developer';",
    "import 'a.dart' if (dart.library.io) 'dart:developer';",
    'void t() { stderr.writeln(error); }',
    'void t() { console.log(error); }',
    'void t() { FlutterError.presentError(details); }',
    'void t() { FlutterError.dumpErrorToConsole(details); }',
  ]) {
    test('guard rejects console output: $source', () {
      expect(consoleOutputViolations('lib/a.dart', source), [
        allOf(startsWith('lib/a.dart:1 '), contains('reportFailure')),
      ]);
      expect(consoleOutputViolations(failureOutputPath, source), isEmpty);
    });
  }

  test('guard allows handled failures and reasoned exceptions', () {
    expect(
      silentCatchViolations('lib/a.dart', '''
void t() {
  try { a(); } catch (e, s) { reportFailure(FailureSite.sync, e, s); }
  try { a(); } catch (_) { rethrow; }
  try { a(); } catch (_) {
    // ignore: silent_catch, the caller already received it
  }
  f.then((_) {}, onError: (Object e, StackTrace s) => b(e));
  f.catchError((_) => 0);
  try { a(); } catch (_) { return false; }
  try { a(); } catch (_) { failed = true; return null; }
  g(onDone: () {});
}
'''),
      isEmpty,
    );
  });

  test('new layers respect dependency boundaries', () {
    final violations = <String>[];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      const migratedFeatures = <String>[];
      final guarded =
          file.path == 'lib/main.dart' ||
          file.path.startsWith('lib/app/') ||
          file.path.startsWith('lib/core/') ||
          file.path.startsWith('lib/shared/') ||
          migratedFeatures.any(
            (name) => file.path.startsWith('lib/features/$name/'),
          );
      if (!guarded) continue;
      violations.addAll(
        architectureViolations(file.path, file.readAsStringSync()),
      );
    }
    expect(violations, isEmpty);
  });

  test('guard rejects domain dependencies through relative, package and conditional imports', () {
    for (final source in [
      "import 'package:flutter/widgets.dart';",
      "export '../data/source.dart';",
      "import 'model.dart' if (dart.library.io) 'dart:io';",
      "import 'package:buff_lisa/data/entity/group.dart';",
      "import 'dart:ui';",
    ]) {
      expect(
        architectureViolations('lib/features/auth/domain/session.dart', source),
        isNotEmpty,
      );
    }
  });

  test('guard allows pure models and core foundations', () {
    expect(
      architectureViolations('lib/features/auth/domain/session.dart', '''
import 'dart:async';
import 'model.dart';
import 'package:buff_lisa/core/failure.dart';
// import 'package:flutter/widgets.dart';
'''),
      isEmpty,
    );
  });

  test('guard prevents presentation bypassing use cases', () {
    for (final target in [
      '../data/source.dart',
      '../domain/session_repository.dart',
      'package:buff_lisa/data/service/global_data_service.dart',
      'package:buff_lisa/features/auth/domain/../data/source.dart',
      'package:openapi/api.dart',
      'package:drift/drift.dart',
    ]) {
      expect(
        architectureViolations(
          'lib/features/auth/presentation/login.dart',
          "import '$target';",
        ),
        isNotEmpty,
      );
    }
    expect(
      architectureViolations(
        'lib/features/auth/presentation/login.dart',
        "import '../domain/sign_in.dart';",
      ),
      isEmpty,
    );
  });

  test('guard prevents data, core and shared UI from depending on presentation or app wiring', () {
    for (final file in [
      'lib/core/failure.dart',
      'lib/shared/button.dart',
      'lib/features/auth/data/source.dart',
    ]) {
      expect(
        architectureViolations(
          file,
          "import 'package:buff_lisa/app/app.dart';",
        ),
        isNotEmpty,
      );
      expect(
        architectureViolations(
          file,
          "export 'package:buff_lisa/features/auth/presentation/login.dart';",
        ),
        isNotEmpty,
      );
    }
  });

  test('bootstrap may report failures but not reach other core code', () {
    expect(
      architectureViolations(
        'lib/app/bootstrap.dart',
        "import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';",
      ),
      isEmpty,
    );
    expect(
      architectureViolations(
        'lib/app/bootstrap.dart',
        "import 'package:buff_lisa/core/sync/sync_coordinator.dart';",
      ),
      isNotEmpty,
    );
  });

  test('entry point only launches the composition root', () {
    expect(
      architectureViolations(
        'lib/main.dart',
        "import 'package:buff_lisa/data/database/database.dart';",
      ),
      isNotEmpty,
    );
    expect(
      architectureViolations(
        'lib/main.dart',
        "import 'package:buff_lisa/app/bootstrap.dart';",
      ),
      isEmpty,
    );
  });

  test(
    'rendering and configuration cannot initialize legacy infrastructure',
    () {
      expect(
        architectureViolations(
          'lib/app/app.dart',
          "import 'package:buff_lisa/data/database/database.dart';",
        ),
        isNotEmpty,
      );
      expect(
        architectureViolations(
          'lib/app/app_configuration.dart',
          "import 'package:flutter/widgets.dart';",
        ),
        isNotEmpty,
      );
      expect(
        architectureViolations(
          'lib/app/production_bootstrap.dart',
          "import 'package:buff_lisa/data/database/database.dart';",
        ),
        isEmpty,
      );
    },
  );

  test('app composition root may install the global XP feedback host', () {
    expect(
      architectureViolations(
        'lib/app/app.dart',
        "import 'package:buff_lisa/features/progression/presentation/xp_gain_banner.dart';",
      ),
      isEmpty,
    );
  });

  test('app composition root may install the web install prompt host', () {
    expect(
      architectureViolations(
        'lib/app/app.dart',
        "import 'package:buff_lisa/features/web_install/presentation/web_install_prompt_host.dart';",
      ),
      isEmpty,
    );
  });
}
