import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

typedef GpsFix = ({
  double lat,
  double lon,
  double? altM,
  double? speedKmh,
  double? accuracyM,
  double? heading,
});

/// The device's own position, for recording next to the car's data. Only
/// used when the user turns "Record GPS position" on.
abstract class GpsSource {
  /// Whether fixes can be had right now, without asking the user anything.
  Future<bool> allowed();

  /// Asks for the permission if needed. Null when granted, otherwise what
  /// to tell the user.
  Future<String?> request();

  Stream<GpsFix> fixes();
}

class GeolocatorGps implements GpsSource {
  static bool _ok(LocationPermission p) =>
      p == LocationPermission.always || p == LocationPermission.whileInUse;

  @override
  Future<bool> allowed() async {
    try {
      return await Geolocator.isLocationServiceEnabled() &&
          _ok(await Geolocator.checkPermission());
    } catch (_) {
      return false; // no location support on this platform
    }
  }

  @override
  Future<String?> request() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return 'Location is switched off on this device.';
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.deniedForever) {
        return 'Location is blocked for Hangar 18. Allow it in the system '
            'settings, then turn this on again.';
      }
      return _ok(p) ? null : 'Location permission was not given.';
    } catch (e) {
      return 'Location is not available here.';
    }
  }

  @override
  Stream<GpsFix> fixes() =>
      Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 0,
        ),
      ).map(
        (p) => (
          lat: p.latitude,
          lon: p.longitude,
          altM: p.altitude.isFinite ? _round(p.altitude, 1) : null,
          // Receivers report a negative speed when they have none.
          speedKmh: p.speed.isFinite && p.speed >= 0
              ? _round(p.speed * 3.6, 1)
              : null,
          accuracyM: p.accuracy.isFinite ? _round(p.accuracy, 1) : null,
          heading: p.heading.isFinite && p.speed > 0.5
              ? _round(p.heading, 0)
              : null,
        ),
      );

  static double _round(double v, int places) =>
      double.parse(v.toStringAsFixed(places));
}

final gpsSourceProvider = Provider<GpsSource>((ref) => GeolocatorGps());
