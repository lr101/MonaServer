const defaultApiHost = 'https://stick-it.lr-projects.de';

String resolveApiHost({
  required String? configuredHost,
  String? pageOrigin,
  String fallbackHost = defaultApiHost,
}) {
  final origin = pageOrigin?.trim();
  if (origin != null && origin.isNotEmpty) {
    return origin.replaceFirst(RegExp(r'/+$'), '');
  }
  final host = configuredHost?.trim();
  if (host == null || host.isEmpty) return fallbackHost;
  return host.replaceFirst(RegExp(r'/+$'), '');
}
