import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/diagnostics/failure_classifier.dart';
import 'package:flutter/foundation.dart';

void installFailureReporting() {
  installFailureReporter(
    FailureReporter(
      classify: classifyFailure,
      now: DateTime.now,
      write: (report) =>
          debugPrint(describeFailure(report, releaseMode: kReleaseMode)),
    ),
  );
  installFailureHooks(releaseMode: kReleaseMode);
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
String describeFailure(FailureReport report, {required bool releaseMode}) =>
    releaseMode
    ? report.summary
    : '${report.summary}\n${report.error}\n${report.stack}';
