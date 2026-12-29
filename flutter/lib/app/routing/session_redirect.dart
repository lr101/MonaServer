import 'package:buff_lisa/core/session/session_status.dart';

String? sessionRedirect({
  required SessionStatus status,
  required bool cleanupRequired,
  required String location,
}) {
  if (cleanupRequired && location != '/logout') return '/logout';
  if (status != SessionStatus.signedIn &&
      !{
        '/login',
        '/web',
        '/logout',
        '/email-login',
        '/email-login/callback',
        '/email-login/code',
      }.contains(location)) {
    return '/login';
  }
  if (status == SessionStatus.signedIn && location == '/login') return '/home';
  return null;
}
