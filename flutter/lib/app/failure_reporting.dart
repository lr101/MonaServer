import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/diagnostics/failure_classifier.dart';
import 'package:flutter/foundation.dart';

void launchWithFailureReporting(Future<void> Function() launch) {
  installFailureReporter(
    FailureReporter(
      classify: classifyFailure,
      now: DateTime.now,
      write: (report) =>
          debugPrint(describeFailure(report, releaseMode: kReleaseMode)),
    ),
  );
  installFailureHooks(releaseMode: kReleaseMode);
  if (kIsWeb) {
    // External: the web engine stores PlatformDispatcher.onError but never calls it.
    guardUncaughtFailures(launch, releaseMode: kReleaseMode);
  } else {
    unawaited(launch());
  }
}

@visibleForTesting
void installFailureHooks({required bool releaseMode}) {
  final presentError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!releaseMode) presentError?.call(details);
    if (details.silent) return;
    reportFailure(
      FailureSite.flutterFramework,
      details.exception,
      details.stack ?? StackTrace.empty,
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    reportFailure(FailureSite.uncaughtAsync, error, stack);
    return releaseMode;
  };
}

@visibleForTesting
void guardUncaughtFailures(
  Future<void> Function() launch, {
  required bool releaseMode,
}) {
  unawaited(
    runZonedGuarded(launch, (error, stack) {
      if (!releaseMode) {
        FlutterError.presentError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
      reportFailure(FailureSite.uncaughtAsync, error, stack);
    }),
  );
}

@visibleForTesting
String describeFailure(FailureReport report, {required bool releaseMode}) =>
    releaseMode
    ? report.summary
    : '${report.summary}\n${report.error}\n${report.stack}';
