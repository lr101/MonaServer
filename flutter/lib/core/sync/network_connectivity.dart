import 'dart:async';

abstract class NetworkConnectivity {
  Future<bool> isOnline();

  Stream<bool> get onStatusChanged;
}
