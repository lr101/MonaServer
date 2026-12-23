import 'package:buff_lisa/features/email_login/domain/email_login_models.dart';

abstract interface class EmailLinkRequestPort {
  Future<void> requestLoginLink(EmailLoginIdentifier identifier);
}

abstract interface class EmailLinkExchangePort {
  Future<EmailLinkExchangeResult> exchange(EmailLinkToken token);
}

abstract interface class EmailLoginCodeExchangePort {
  Future<EmailLinkExchangeResult> exchangeCode(
    EmailLoginIdentifier identifier,
    EmailLoginCode code,
  );
}

abstract interface class EmailLinkLaunchPort {
  String? get location;

  Future<bool> scrub();
}

abstract interface class EmailLoginAdmissionPort {
  EmailLoginSessionSnapshot get session;

  bool isGenerationCurrent(int expectedGeneration);

  Future<EmailLoginAdmissionResult> admit(
    EmailLinkExchange exchange, {
    required int expectedGeneration,
  });

  Future<void> revokeRefreshCredential(EmailLoginCredentials credentials);
}
