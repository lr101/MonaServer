// ignore_for_file: avoid_catching_errors, connectivity_plus throws UnsupportedError on platforms it lacks
import 'dart:async';

import 'package:buff_lisa/core/sync/network_connectivity.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Returns `true` when at least one reported transport is not `none`.
bool isConnectivityOnline(List<ConnectivityResult> results) =>
    results.any((result) => result != ConnectivityResult.none);

/// Production implementation backed by `connectivity_plus` across Web, Android,
/// iOS, and desktop platforms. Tolerates missing platform plugins in tests.
class ConnectivityPlusNetworkConnectivity implements NetworkConnectivity {
  ConnectivityPlusNetworkConnectivity([Connectivity? connectivity])
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  @override
  Future<bool> isOnline() async {
    try {
      final results = await _connectivity.checkConnectivity();
      return isConnectivityOnline(results);
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    } on UnsupportedError {
      return true;
    }
  }

  @override
  Stream<bool> get onStatusChanged async* {
    // Probe the method channel first before activating the EventChannel:
    // EventChannel reports MissingPluginException directly to FlutterError in
    // headless widget tests when no native connectivity plugin is registered.
    try {
      await _connectivity.checkConnectivity();
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    } on UnsupportedError {
      return;
    }
    try {
      yield* _connectivity.onConnectivityChanged
          .map(isConnectivityOnline)
          .handleError((Object _) {})
          .distinct();
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    } on UnsupportedError {
      return;
    }
  }
}

final networkConnectivityProvider = Provider<NetworkConnectivity>(
  (ref) => ConnectivityPlusNetworkConnectivity(),
);
