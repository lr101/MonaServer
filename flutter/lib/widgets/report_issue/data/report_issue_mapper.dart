import 'package:buff_lisa/widgets/report_issue/report_issue_submission.dart';
import 'package:openapi/api.dart';

extension ReportIssueMapper on ReportIssueSubmission {
  ReportDto toReportDto() {
    final request = toRequest();
    return ReportDto(
      userId: request.userId,
      report: request.report,
      message: request.message,
      targetId: request.targetId,
      targetKind: request.targetKind,
    );
  }
}
