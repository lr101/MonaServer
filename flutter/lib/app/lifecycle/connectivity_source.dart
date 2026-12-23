import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/core/sync/network_connectivity.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

bool isConnectivityOnline(List<ConnectivityResult> results) =>
    results.any((result) => result != ConnectivityResult.none);

class ConnectivityPlusNetworkConnectivity implements NetworkConnectivity {
  ConnectivityPlusNetworkConnectivity([Connectivity? connectivity])
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  static bool _isUnavailable(Object error) =>
      error is MissingPluginException ||
      error is PlatformException ||
      error is UnsupportedError;

  @override
  Future<bool> isOnline() async {
    try {
      return isConnectivityOnline(await _connectivity.checkConnectivity());
    } catch (error, stack) {
      if (!_isUnavailable(error)) rethrow;
      reportFailure(FailureSite.connectivity, error, stack);
      return true;
    }
  }

  @override
  Stream<bool> get onStatusChanged async* {
    try {
      // External: without a native plugin, EventChannel reports to FlutterError instead of throwing, so probe the method channel first.
      await _connectivity.checkConnectivity();
      yield* _connectivity.onConnectivityChanged
          .map(isConnectivityOnline)
          .handleError((Object error, StackTrace stack) {
            reportFailure(FailureSite.connectivity, error, stack);
          })
          .distinct();
    } catch (error, stack) {
      if (!_isUnavailable(error)) rethrow;
      reportFailure(FailureSite.connectivity, error, stack);
    }
  }
}

final networkConnectivityProvider = Provider<NetworkConnectivity>(
  (ref) => ConnectivityPlusNetworkConnectivity(),
);
