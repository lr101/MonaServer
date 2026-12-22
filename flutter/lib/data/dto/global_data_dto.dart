import 'package:buff_lisa/core/session/session_status.dart';
import 'package:buff_lisa/data/config/api_host.dart';
import 'package:camera/camera.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

@immutable
class GlobalDataDto {
  SessionStatus get sessionStatus => userId == null
      ? SessionStatus.signedOut
      : refreshToken?.isNotEmpty == true
      ? SessionStatus.signedIn
      : SessionStatus.expired;
  final String? userId;
  final String? refreshToken;
  /// Changes when local account data is reset without a new login. Everything
  /// scoped to a session treats a new epoch like a new account.
  final int sessionEpoch;
  final String? accessToken;
  String get host => resolveApiHost(configuredHost: dotenv.env['API_HOST']);
  final List<CameraDescription> cameras;

  const GlobalDataDto({
    required this.userId,
    required this.refreshToken,
    required this.cameras,
    this.sessionEpoch = 0,
    this.accessToken,
  });

  GlobalDataDto copyWith({
    String? userId,
    String? refreshToken,
    String? accessToken,
    List<CameraDescription>? cameras,
    int? sessionEpoch,
  }) {
    return GlobalDataDto(
      userId: userId ?? this.userId,
      refreshToken: refreshToken ?? this.refreshToken,
      accessToken: accessToken ?? this.accessToken,
      cameras: cameras ?? this.cameras,
      sessionEpoch: sessionEpoch ?? this.sessionEpoch,
    );
  }
}
