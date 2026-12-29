enum WebInstallPlatform {
  unsupported,
  chromium,
  iosSafari,
  iosBrowser,
  macSafari,
  firefoxAndroid,
  otherWeb,
}

enum WebInstallOutcome {
  accepted,
  dismissed,
  unavailable,
}

class WebInstallInstructions {
  const WebInstallInstructions({
    required this.headline,
    required this.settingsSubtitle,
    required this.popupSubtitle,
    required this.steps,
  });

  final String headline;
  final String settingsSubtitle;
  final String popupSubtitle;
  final List<String> steps;
}

WebInstallPlatform classifyWebInstallPlatform({
  required String userAgent,
  required int maxTouchPoints,
}) {
  final ua = userAgent;
  final isIosDevice =
      RegExp('iPhone|iPad|iPod', caseSensitive: false).hasMatch(ua) ||
      (RegExp('Macintosh', caseSensitive: false).hasMatch(ua) &&
          maxTouchPoints > 1);
  if (isIosDevice) {
    final isThirdPartyIosBrowser = RegExp(
      'CriOS|FxiOS|EdgiOS|OPiOS|DuckDuckGo',
      caseSensitive: false,
    ).hasMatch(ua);
    return isThirdPartyIosBrowser
        ? WebInstallPlatform.iosBrowser
        : WebInstallPlatform.iosSafari;
  }

  final isAndroid = RegExp('Android', caseSensitive: false).hasMatch(ua);
  final isFirefox = RegExp('Firefox|FxiOS', caseSensitive: false).hasMatch(ua);
  if (isAndroid && isFirefox) {
    return WebInstallPlatform.firefoxAndroid;
  }

  final isChromium = RegExp(
    'Chrome|Chromium|Edg/|EdgA/|OPR/|SamsungBrowser',
    caseSensitive: false,
  ).hasMatch(ua);
  if (isChromium && !isFirefox) {
    return WebInstallPlatform.chromium;
  }

  final isMacSafari =
      RegExp('Macintosh', caseSensitive: false).hasMatch(ua) &&
      RegExp('Safari', caseSensitive: false).hasMatch(ua) &&
      !isChromium &&
      !isFirefox;
  if (isMacSafari) {
    return WebInstallPlatform.macSafari;
  }

  return WebInstallPlatform.otherWeb;
}

WebInstallInstructions webInstallInstructionsFor(WebInstallPlatform platform) {
  switch (platform) {
    case WebInstallPlatform.iosSafari:
      return const WebInstallInstructions(
        headline: 'Add Stick-It to your Home Screen',
        settingsSubtitle: 'Add Stick-It to your home screen from Safari.',
        popupSubtitle:
            'Add Stick-It to your home screen for full-screen, one-tap access.',
        steps: [
          "Tap the Share button in Safari's toolbar.",
          'Scroll down and choose "Add to Home Screen".',
          'Tap "Add" to install Stick-It as an app.',
        ],
      );
    case WebInstallPlatform.iosBrowser:
      return const WebInstallInstructions(
        headline: 'Add Stick-It to your Home Screen',
        settingsSubtitle: 'Add Stick-It to your home screen on iOS.',
        popupSubtitle:
            'Add Stick-It to your home screen for full-screen, one-tap access.',
        steps: [
          'Tap the Share button in your browser toolbar (or open this page in Safari).',
          'Choose "Add to Home Screen".',
          'Tap "Add" to install Stick-It as an app.',
        ],
      );
    case WebInstallPlatform.macSafari:
      return const WebInstallInstructions(
        headline: 'Add Stick-It to your Dock',
        settingsSubtitle: 'Add Stick-It to your Dock from Safari.',
        popupSubtitle:
            'Add Stick-It to your Dock for faster, app-like access.',
        steps: [
          'Open the File menu in Safari (or click the Share button).',
          'Choose "Add to Dock".',
          'Click "Add" to keep Stick-It in your Dock.',
        ],
      );
    case WebInstallPlatform.firefoxAndroid:
      return const WebInstallInstructions(
        headline: 'Install Stick-It on Android',
        settingsSubtitle: "Install Stick-It from Firefox's browser menu.",
        popupSubtitle:
            'Add Stick-It to your home screen for faster, full-screen access.',
        steps: [
          'Tap the browser menu button (three dots).',
          'Choose "Install" or "Add app to Home screen".',
          'Confirm to add Stick-It to your home screen.',
        ],
      );
    case WebInstallPlatform.chromium:
      return const WebInstallInstructions(
        headline: 'Install Stick-It from your browser',
        settingsSubtitle: 'Install Stick-It as a standalone browser app.',
        popupSubtitle:
            'Add Stick-It to your home screen or desktop for faster access.',
        steps: [
          "Open the install icon in your browser's address bar or tap the browser menu.",
          'Select "Install Stick-It" or "Add to Home screen".',
          'Confirm to launch Stick-It in its own app window.',
        ],
      );
    case WebInstallPlatform.otherWeb:
    case WebInstallPlatform.unsupported:
      return const WebInstallInstructions(
        headline: 'Install Stick-It as a browser app',
        settingsSubtitle:
            'Use your browser menu to add Stick-It as an app if supported.',
        popupSubtitle:
            'Add Stick-It to your home screen or desktop for faster access.',
        steps: [
          "Open your browser's menu or address bar options.",
          'Look for "Install app", "Add to Home Screen", or "Add to Dock".',
          'If your browser does not support installing web apps, open Stick-It in Chrome, Edge, or Safari.',
        ],
      );
  }
}

class WebInstallState {
  const WebInstallState({
    required this.isWebPlatform,
    required this.isInstalled,
    required this.canPromptNativeInstall,
    required this.platform,
    this.isPrompting = false,
    this.dismissedInSession = false,
    this.dismissedUntil,
  });

  const WebInstallState.unsupported()
    : isWebPlatform = false,
      isInstalled = false,
      canPromptNativeInstall = false,
      platform = WebInstallPlatform.unsupported,
      isPrompting = false,
      dismissedInSession = false,
      dismissedUntil = null;

  final bool isWebPlatform;
  final bool isInstalled;
  final bool canPromptNativeInstall;
  final WebInstallPlatform platform;
  final bool isPrompting;
  final bool dismissedInSession;
  final DateTime? dismissedUntil;

  bool get isVisibleInSettings =>
      isWebPlatform && platform != WebInstallPlatform.unsupported;

  bool get supportsManualAutoPopup =>
      platform == WebInstallPlatform.iosSafari ||
      platform == WebInstallPlatform.iosBrowser ||
      platform == WebInstallPlatform.firefoxAndroid;

  bool get canOfferAutoPopup =>
      isWebPlatform &&
      !isInstalled &&
      !dismissedInSession &&
      (canPromptNativeInstall || supportsManualAutoPopup);

  bool shouldShowAutoPopup(DateTime now) {
    if (!canOfferAutoPopup) return false;
    final until = dismissedUntil;
    if (until != null && now.isBefore(until)) return false;
    return true;
  }

  WebInstallInstructions get instructions =>
      webInstallInstructionsFor(platform);

  WebInstallState copyWith({
    bool? isWebPlatform,
    bool? isInstalled,
    bool? canPromptNativeInstall,
    WebInstallPlatform? platform,
    bool? isPrompting,
    bool? dismissedInSession,
    DateTime? dismissedUntil,
    bool clearDismissedUntil = false,
  }) => WebInstallState(
    isWebPlatform: isWebPlatform ?? this.isWebPlatform,
    isInstalled: isInstalled ?? this.isInstalled,
    canPromptNativeInstall:
        canPromptNativeInstall ?? this.canPromptNativeInstall,
    platform: platform ?? this.platform,
    isPrompting: isPrompting ?? this.isPrompting,
    dismissedInSession: dismissedInSession ?? this.dismissedInSession,
    dismissedUntil: clearDismissedUntil
        ? null
        : (dismissedUntil ?? this.dismissedUntil),
  );
}
