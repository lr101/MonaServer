import 'dart:async';

/// Reports whether the device currently has a network connection and emits
/// transitions when connectivity changes.
abstract class NetworkConnectivity {
  /// Returns `false` when the platform reports no network connection.
  /// Defaults to `true` when connectivity inspection is unavailable.
  Future<bool> isOnline();

  /// Emits `true` when online and `false` when offline on network changes.
  Stream<bool> get onStatusChanged;
}
