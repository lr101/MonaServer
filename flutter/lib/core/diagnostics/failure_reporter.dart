enum FailureSite {
  accessTokenStorage,
  achievementCache,
  appLinks,
  appUpdate,
  batchRead,
  cameraCapture,
  cameraPreview,
  cameraZoom,
  connectivity,
  districtRanking,
  draftCache,
  emailLogin,
  feedPrefetch,
  flutterFramework,
  imageCache,
  imageDownload,
  imageUrls,
  launchLink,
  likes,
  mapControls,
  mapTiles,
  notifications,
  passwordRecovery,
  pendingPins,
  photoCache,
  photoHistory,
  photoLocation,
  photoUpdateCache,
  pinUpload,
  preferences,
  profileImages,
  remoteImage,
  revokeCredential,
  secureStorage,
  sessionExpiry,
  startup,
  sync,
  tileStore,
  uncaughtAsync,
  webInstall,
  xpRefresh,
}

enum FailureCategory {
  malformedData,
  platform,
  programming,
  rejected,
  server,
  storage,
  unexpected,
}

final class FailureReport {
  const FailureReport({
    required this.site,
    required this.category,
    required this.error,
    required this.stack,
  });

  final FailureSite site;
  final FailureCategory category;
  final Object error;
  final StackTrace stack;

  String get summary =>
      'failure site=${site.name} category=${category.name} type=${error.runtimeType}';
}

final class FailureReporter {
  FailureReporter({
    required this.classify,
    required this.now,
    required this.write,
  });

  static const repeatAfter = Duration(minutes: 5);

  final FailureCategory? Function(Object error) classify;
  final DateTime Function() now;
  final void Function(FailureReport report) write;
  final _lastReported = <(FailureSite, FailureCategory), DateTime>{};

  void report(FailureSite site, Object error, StackTrace stack) {
    try {
      final category = classify(error);
      if (category == null) return;
      final time = now();
      final last = _lastReported[(site, category)];
      if (last != null && time.difference(last).abs() < repeatAfter) return;
      _lastReported[(site, category)] = time;
      write(
        FailureReport(
          site: site,
          category: category,
          error: error,
          stack: stack,
        ),
      );
    } catch (_) {
      // ignore: silent_catch, a broken reporter must not break the app it observes
    }
  }
}

FailureReporter? _installed;

void installFailureReporter(FailureReporter reporter) => _installed = reporter;

void reportFailure(FailureSite site, Object error, StackTrace stack) =>
    _installed?.report(site, error, stack);
