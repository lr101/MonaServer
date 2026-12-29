import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

bool isPinWithinPresenceRange(Position? userPosition, PinEntity pin) {
  if (userPosition == null) return false;
  return const Distance().as(
        LengthUnit.Meter,
        LatLng(userPosition.latitude, userPosition.longitude),
        LatLng(pin.latitude, pin.longitude),
      ) <=
      50;
}
