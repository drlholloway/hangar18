/// Decoders for whole replies: live data, supported-PID bitmaps, trouble
/// codes and the VIN.
library;

import 'dtc.dart';
import 'messages.dart';
import 'pids.dart';

/// Decoded service 01 (or 02) data from one ECU.
class LiveData {
  const LiveData(this.ecu, this.pid, this.data, this.values);
  final String ecu;
  final int pid;

  /// Data bytes after the PID (and after the frame number for service 02).
  final List<int> data;

  /// Empty when the PID is not in the table or the reply was too short.
  final Map<String, Object> values;
}

/// Picks the replies to a service 01 or 02 request for [pid] out of
/// [messages]. Anything else (a late reply to an earlier request, a negative
/// response) is ignored.
/// The messages with the lowest ECU address first: on CAN that is the
/// engine controller (7E8), whichever module happened to answer first.
/// Replies without an address keep their order.
List<ObdMessage> _engineFirst(List<ObdMessage> messages) {
  final sorted = List.of(messages);
  // A stable sort, so one ECU's messages stay in the order they came.
  for (var i = 1; i < sorted.length; i++) {
    final m = sorted[i];
    var j = i - 1;
    while (j >= 0 && sorted[j].ecu.compareTo(m.ecu) > 0) {
      sorted[j + 1] = sorted[j];
      j--;
    }
    sorted[j + 1] = m;
  }
  return sorted;
}

/// Each ECU's answer to one PID, the engine controller's first: several
/// modules answer some PIDs (the transmission answers 01 with its own,
/// mostly empty, monitor status), and they do not answer in a fixed order.
List<LiveData> decodeLiveData(List<ObdMessage> messages, int pid,
    {int service = 0x01}) {
  final out = <LiveData>[];
  // Service 02 replies carry the freeze frame number after the PID.
  final skip = service == 0x02 ? 3 : 2;
  for (final m in _engineFirst(messages)) {
    final b = m.bytes;
    if (b.length < skip || b[0] != service + 0x40 || b[1] != pid) continue;
    final data = b.sublist(skip);
    out.add(
        LiveData(m.ecu, pid, data, pidTable[pid]?.decode(data) ?? const {}));
  }
  return out;
}

/// Splits the reply to a service 01 request for several PIDs at once
/// (`010C0D04`) into its parts, by PID. The reply is one run of
/// `pid data pid data`, so each PID's length must be known; parsing stops at
/// the first one that is not in the table or was not asked for. An ECU may
/// leave out PIDs it does not support. The ECU with the lowest address (the
/// engine controller) that reports a PID wins.
Map<int, LiveData> decodeMultiLiveData(
    List<ObdMessage> messages, List<int> pids) {
  final out = <int, LiveData>{};
  for (final m in _engineFirst(messages)) {
    final b = m.bytes;
    if (b.isEmpty || b[0] != 0x41) continue;
    var i = 1;
    while (i < b.length) {
      final pid = b[i];
      final def = pidTable[pid];
      if (def == null || !pids.contains(pid)) break;
      if (i + 1 + def.bytes > b.length) break;
      final data = b.sublist(i + 1, i + 1 + def.bytes);
      out.putIfAbsent(
          pid, () => LiveData(m.ecu, pid, data, def.decode(data) ?? const {}));
      i += 1 + def.bytes;
    }
  }
  return out;
}

/// Whether a reply to service 04 says the codes were cleared. Returns null
/// on success, otherwise why not: the UDS negative response code in words,
/// or that nothing answered.
String? clearCodesFailure(List<ObdMessage> messages) {
  String? refusal;
  for (final m in messages) {
    final b = m.bytes;
    if (b.isNotEmpty && b[0] == 0x44) return null;
    if (b.length >= 3 && b[0] == 0x7F && b[1] == 0x04) {
      refusal = switch (b[2]) {
        0x22 => 'the car refused: conditions not correct '
            '(usually: switch the engine off, ignition on)',
        0x11 || 0x12 => 'the car does not support clearing codes this way',
        0x78 => 'the car is still working on it',
        _ => 'the car refused (code ${b[2].toRadixString(16).toUpperCase()})',
      };
    }
  }
  return refusal ?? 'the car did not answer';
}

/// The PIDs a support bitmap reply (PID [base] = 00, 20, 40...) says exist,
/// merged across ECUs.
Set<int> decodeSupportedPids(List<ObdMessage> messages, int base,
    {int service = 0x01}) {
  final out = <int>{};
  for (final d in decodeLiveData(messages, base, service: service)) {
    if (d.data.length < 4) continue;
    for (var i = 0; i < 32; i++) {
      if (d.data[i ~/ 8] & (0x80 >> (i % 8)) != 0) out.add(base + i + 1);
    }
  }
  return out;
}

/// Trouble codes by ECU from a service 03, 07 or 0A reply. An ECU that
/// answered with no codes is present with an empty list.
Map<String, List<String>> decodeDtcs(List<ObdMessage> messages, DtcKind kind,
    {required bool can}) {
  final out = <String, List<String>>{};
  for (final m in messages) {
    final b = m.bytes;
    if (b.isEmpty || b[0] != kind.service + 0x40) continue;
    final codes = out.putIfAbsent(m.ecu, () => []);
    // CAN replies carry a count byte after the service byte; older buses
    // send three codes per message, zero padded.
    for (var i = can ? 2 : 1; i + 1 < b.length; i += 2) {
      if (b[i] == 0 && b[i + 1] == 0) continue;
      final code = dtcFromBytes(b[i], b[i + 1]);
      if (!codes.contains(code)) codes.add(code);
    }
  }
  return out;
}

/// The DTC that triggered freeze frame 0 (service 02 PID 02), or null when
/// no frame is stored.
String? decodeFreezeFrameDtc(List<ObdMessage> messages) {
  for (final d in decodeLiveData(messages, 0x02, service: 0x02)) {
    if (d.data.length >= 2 && (d.data[0] != 0 || d.data[1] != 0)) {
      return dtcFromBytes(d.data[0], d.data[1]);
    }
  }
  return null;
}

/// The VIN from a service 09 PID 02 reply, or null if none is usable.
String? decodeVin(List<ObdMessage> messages, {required bool can}) {
  final byEcu = <String, List<int>>{};
  for (final m in messages) {
    final b = m.bytes;
    if (b.length < 3 || b[0] != 0x49 || b[1] != 0x02) continue;
    // After 49 02 comes an item count (CAN) or a message number (older
    // buses, five messages of four characters); skip it either way.
    byEcu.putIfAbsent(m.ecu, () => []).addAll(b.skip(3));
  }
  for (final bytes in byEcu.values) {
    final vin = String.fromCharCodes(
        bytes.where((c) => c >= 0x30 && c <= 0x5A && (c <= 0x39 || c >= 0x41)));
    if (vin.length >= 17) return vin.substring(vin.length - 17);
    if (can && vin.isNotEmpty) return vin;
  }
  return null;
}

/// The data bytes of a positive reply to `22 <did>`, or null when no ECU
/// gave one (negative responses and other traffic are ignored).
List<int>? decodeDataById(List<ObdMessage> messages, int did) {
  for (final m in messages) {
    final b = m.bytes;
    if (b.length >= 3 &&
        b[0] == 0x62 &&
        b[1] == did >> 8 &&
        b[2] == did & 0xFF) {
      return b.sublist(3);
    }
  }
  return null;
}

/// The identifiers a support bitmap for service 22 announces. Subaru lays
/// its extended data out the way service 01 does: identifier `base`
/// (`1000`, `1020`...) answers four bytes, one bit for each of the next 32,
/// the last bit saying whether another bitmap follows.
List<int> decodeSupportedDids(List<int> data, int base) => [
      if (data.length >= 4)
        for (var i = 0; i < 32; i++)
          if (data[i >> 3] & (0x80 >> (i & 7)) != 0) base + i + 1,
    ];

/// Volts from an `ATRV` reply such as `12.4V`.
double? decodeAdapterVoltage(String text) {
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*V?', caseSensitive: false)
      .firstMatch(text.trim());
  return m == null ? null : double.tryParse(m.group(1)!);
}
