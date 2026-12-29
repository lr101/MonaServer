@TestOn('browser')
library;

import 'dart:async';

import 'package:buff_lisa/app/failure_reporting.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an unawaited failing future is reported once in the browser', () async {
    final output = <String>[];
    final zoneErrors = <Object>[];
    final print = debugPrint;
    final onError = FlutterError.onError;
    final present = FlutterError.presentError;
    debugPrint = (message, {wrapWidth}) => output.add(message ?? '');
    FlutterError.presentError = (details) => zoneErrors.add(details.exception);
    final launched = Completer<void>();

    launchWithFailureReporting(() async {
      WidgetsFlutterBinding.ensureInitialized();
      await Future<void>.delayed(Duration.zero);
      runApp(const SizedBox());
      unawaited(Future<void>.error(StateError('dropped')));
      Timer.run(launched.complete);
    });
    await launched.future;
    debugPrint = print;
    FlutterError.onError = onError;
    FlutterError.presentError = present;

    expect(zoneErrors, [isA<StateError>()]);
    expect(output.where((line) => line.startsWith('failure site=')), [
      startsWith('failure site=uncaughtAsync category=programming'),
    ]);
  });
}
