import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/diagnostics/failure_classifier.dart';

List<FailureReport> captureFailureReports({
  DateTime Function() now = DateTime.now,
}) {
  final reports = <FailureReport>[];
  installFailureReporter(
    FailureReporter(classify: classifyFailure, now: now, write: reports.add),
  );
  return reports;
}
