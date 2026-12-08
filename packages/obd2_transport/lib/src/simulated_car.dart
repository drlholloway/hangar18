import 'dart:math' as math;

import 'package:obd2_protocol/obd2_protocol.dart';

/// A made-up car for the demo adapter: a cold start, twenty seconds of idle,
/// then a repeating minute of accelerate / cruise / coast / idle.
///
/// It has a lean bank 1 (long-term trim near +15 %, stored P0171 with a
/// freeze frame) and a cylinder 1 misfire that turns up as pending P0301
/// after 45 seconds, so a demo log has something to find.
class SimulatedCar {
  SimulatedCar({this.ignitionOn = true});

  /// Not a real VIN: the letter O never appears in one.
  static const vin = '1OBD2TECHDEM00001';

  /// With the ignition off the car does not answer at all.
  bool ignitionOn;

  /// When the codes were last cleared, in seconds of engine time. The lean
  /// condition is still there, so P0171 comes back as pending 20 s later.
  double? clearedAt;

  /// A manufacturer-specific value for the demo: oil temperature at
  /// identifier 1101 on the engine controller, one byte, degrees C + 40.
  static const demoExtended = ExtendedPid(
    key: 'demo_oil_c',
    label: 'Oil temperature (demo)',
    unit: '°C',
    header: '7E0',
    did: 0x1101,
    add: -40,
    decimals: 0,
  );

  static const _engine = <int>{
    0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10,
    0x11, 0x14, 0x15, 0x1C, 0x1F, 0x21, 0x2F, 0x31, 0x33, 0x42, 0x44, 0x46,
    0x49, 0x51, //
  };

  /// The engine controller's reply to a request, or null for none.
  List<int>? engineReply(List<int> req, Duration t) => _reply(req, t, _engine);

  /// The transmission controller only knows vehicle speed.
  List<int>? transmissionReply(List<int> req, Duration t) => switch (req) {
        [0x01, _] => _reply(req, t, const {0x0D}),
        [0x03] => const [0x43, 0x00],
        [0x07] => const [0x47, 0x00],
        _ => null,
      };

  List<int>? _reply(List<int> req, Duration t, Set<int> supported) {
    if (!ignitionOn || req.isEmpty) return null;
    final s = t.inMilliseconds / 1000;
    switch (req[0]) {
      case 0x01 when req.length == 2:
        final d = _pid(req[1], s, supported);
        return d == null ? null : [0x41, req[1], ...d];
      case 0x01 when req.length > 2 && req.length <= 7:
        // Several PIDs at once: answer the ones this controller has.
        final out = <int>[0x41];
        for (final p in req.skip(1)) {
          final d = _pid(p, s, supported);
          if (d != null) out.addAll([p, ...d]);
        }
        return out.length == 1 ? null : out;
      case 0x04:
        if (!supported.contains(0x0C)) return const [0x44];
        clearedAt = s;
        return const [0x44];
      case 0x22 when req.length == 3:
        if (!supported.contains(0x0C)) return null;
        // Support bitmaps, laid out as Subaru does: nothing until 1101.
        if (req[2] & 0x1F == 0 && req[1] == 0x10) {
          return [0x62, req[1], req[2], 0x00, 0x00, 0x00, 0x01];
        }
        if (req[1] == 0x11 && req[2] == 0x00) {
          return const [0x62, 0x11, 0x00, 0x80, 0x00, 0x00, 0x00];
        }
        if (req[1] == 0x11 && req[2] == 0x01) {
          return [0x62, 0x11, 0x01, (_Moment(s).coolant * 0.93 + 40).round()];
        }
        return const [0x7F, 0x22, 0x31]; // request out of range
      case 0x02 when req.length == 3 && req[2] == 0:
        // Freeze frame for P0171, captured at a warm cruise.
        if (!supported.contains(0x0C)) return null;
        if (clearedAt != null) {
          return req[1] == 0x02 ? const [0x42, 0x02, 0x00, 0x00, 0x00] : null;
        }
        if (req[1] == 0x02) return const [0x42, 0x02, 0x00, 0x01, 0x71];
        final d = _pid(req[1], 34.0, supported, warm: true);
        return d == null ? null : [0x42, req[1], 0x00, ...d];
      case 0x03:
        return clearedAt != null
            ? const [0x43, 0x00]
            : const [0x43, 0x01, 0x01, 0x71];
      case 0x07:
        final c = clearedAt;
        if (c != null) {
          return s >= c + 20
              ? const [0x47, 0x01, 0x01, 0x71]
              : const [0x47, 0x00];
        }
        return s >= 45 ? const [0x47, 0x01, 0x03, 0x01] : const [0x47, 0x00];
      case 0x0A:
        return const [0x4A, 0x00];
      case 0x09 when req.length == 2 && req[1] == 0x02:
        return [0x49, 0x02, 0x01, ...vin.codeUnits];
    }
    return null;
  }

  List<int>? _pid(int pid, double s, Set<int> supported, {bool warm = false}) {
    if (isSupportBitmapPid(pid)) {
      if (pid > 0x40) return null;
      final b = [0, 0, 0, 0];
      for (final p in supported) {
        if (p > pid && p <= pid + 0x20) {
          b[(p - pid - 1) ~/ 8] |= 0x80 >> ((p - pid - 1) % 8);
        }
      }
      // Bit for "the next range exists".
      if (supported.any((p) => p > pid + 0x20)) b[3] |= 0x01;
      return b;
    }
    if (!supported.contains(pid)) return null;
    final m = _Moment(s, warm: warm);
    int u8(num v) => v.round().clamp(0, 255);
    List<int> u16(num v) {
      final n = v.round().clamp(0, 65535);
      return [n >> 8, n & 0xFF];
    }

    int pct(num v) => u8(v * 255 / 100);
    int trim(num v) => u8(v * 128 / 100 + 128);
    return switch (pid) {
      // MIL on, one stored code; spark ignition; evap monitor incomplete
      0x01 => clearedAt != null
          // Light off, no codes, and every monitor back to "not ready".
          ? const [0x00, 0x07, 0x65, 0x65]
          : const [0x81, 0x07, 0x65, 0x04],
      0x03 => [m.closedLoop ? 0x02 : 0x01, 0x00],
      0x04 => [pct(m.load)],
      0x05 => [u8(m.coolant + 40)],
      0x06 => [trim(m.stft)],
      0x07 => [trim(m.closedLoop ? 14.8 : 0)],
      0x0B => [u8(m.map)],
      0x0C => u16(m.rpm * 4),
      0x0D => [u8(m.speed)],
      0x0E => [u8((m.timing + 64) * 2)],
      0x0F => [u8(24 + 40)],
      0x10 => u16(m.maf * 100),
      0x11 => [pct(m.throttle)],
      0x14 => [u8(m.o2Upstream * 200), trim(m.stft)],
      0x15 => [u8(0.62 * 200), 0xFF],
      0x1C => const [0x01], // OBD-II as defined by CARB
      0x1F => u16(s),
      0x21 => u16(212),
      0x2F => [pct(61.5)],
      0x31 => u16(8431),
      0x33 => const [99],
      0x42 => u16((14.1 + 0.1 * math.sin(s / 3)) * 1000),
      0x44 => u16(65536 / 2),
      0x46 => [u8(18 + 40)],
      0x49 => [pct(m.throttle * 0.9 + 4)],
      0x51 => const [0x01],
      _ => null,
    };
  }
}

/// The car's state at one instant.
class _Moment {
  _Moment(double s, {bool warm = false}) {
    coolant = warm ? 91 : 18 + 73 * (1 - math.exp(-s / 90));
    closedLoop = coolant > 40;
    final cold = ((60 - coolant) / 40).clamp(0.0, 1.0); // fast idle when cold
    final wobble = math.sin(s * 1.7);
    // 20 s of idle, then a 60 s cycle.
    final u = s < 20 ? 55.0 : (s - 20) % 60;
    if (u < 15) {
      // accelerate
      speed = 92 * u / 15;
      throttle = 46 + 4 * wobble;
      load = 72;
      map = 84;
      rpm = 1500 + 1700 * ((u % 5) / 5) + speed * 6;
      timing = 18;
    } else if (u < 40) {
      // cruise
      speed = 92 + 3 * math.sin(s / 4);
      throttle = 21 + 2 * wobble;
      load = 38;
      map = 46;
      rpm = 2150 + 40 * wobble;
      timing = 31;
    } else if (u < 52) {
      // coast down, fuel cut
      speed = 92 * (52 - u) / 12;
      throttle = 0;
      load = 9;
      map = 22;
      rpm = 900 + speed * 13;
      timing = 12;
    } else {
      // idle
      speed = 0;
      throttle = 14.5;
      load = 24 + 6 * cold;
      map = 31;
      rpm = 760 + 450 * cold + 25 * wobble;
      timing = 9 + 2 * wobble;
    }
    maf = rpm * load / 6500 + 0.6;
    // Lean bank: trims sit high and the upstream sensor spends more time low.
    stft = closedLoop ? 6 + 4 * math.sin(s * 2.1) : 0;
    o2Upstream = closedLoop ? 0.38 + 0.36 * math.sin(s * 5.3) : 0.1;
  }

  late final double coolant, speed, throttle, load, map, rpm, timing, maf;
  late final double stft, o2Upstream;
  late final bool closedLoop;
}
