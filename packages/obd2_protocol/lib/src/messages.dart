/// Turns the hex lines of a reply into one message per responding ECU,
/// reassembling ISO-TP multi-frame replies on CAN.
library;

import 'hex.dart';

/// One diagnostic message from one ECU: service byte first, no transport
/// framing.
class ObdMessage {
  const ObdMessage(this.ecu, this.bytes);

  /// The responder: CAN identifier (`7E8`, `18DAF110`), the source byte on
  /// older buses (`10`), or empty when the adapter has headers off.
  final String ecu;
  final List<int> bytes;

  /// The request's service, recovered from the reply's `service + 0x40`.
  int get service => bytes.isEmpty ? -1 : bytes[0] - 0x40;

  /// A negative response (`7F <service> <code>`).
  bool get isNegative => bytes.isNotEmpty && bytes[0] == 0x7F;

  @override
  String toString() => 'ObdMessage($ecu ${hexBytes(bytes, spaced: true)})';
}

/// Parses reply [lines] (as cleaned by `ElmReply`).
///
/// [can] says whether the bus is CAN (ISO-TP framing) and [headers] whether
/// the adapter was told to print headers (`ATH1`). Lines that are not hex
/// are skipped: a clone adapter's stray text must not lose the rest.
List<ObdMessage> parseMessages(
  List<String> lines, {
  required bool can,
  required bool headers,
}) {
  if (!headers) return _headersOff(lines);
  return can ? _canHeaders(lines) : _legacyHeaders(lines);
}

List<ObdMessage> _canHeaders(List<String> lines) {
  final out = <ObdMessage>[];
  final pending = <String, _Assembly>{};
  for (final raw in lines) {
    final s = raw.replaceAll(' ', '').toUpperCase();
    if (!isHex(s)) continue;
    // 11-bit identifiers print as 3 hex digits, 29-bit ones as 8, and the
    // payload is whole bytes, so the parity of the length tells them apart.
    final idLen = s.length.isOdd ? 3 : 8;
    if (s.length < idLen + 2) continue;
    final ecu = s.substring(0, idLen);
    final List<int> b;
    try {
      b = parseHex(s.substring(idLen));
    } on FormatException {
      continue;
    }
    switch (b[0] >> 4) {
      case 0: // single frame
        final n = b[0] & 0x0F;
        if (n == 0 || b.length < 2) continue;
        out.add(ObdMessage(ecu, _take(b, 1, n)));
      case 1: // first frame
        if (b.length < 2) continue;
        final total = ((b[0] & 0x0F) << 8) | b[1];
        final a = _Assembly(total, out.length)..data.addAll(b.skip(2));
        pending[ecu] = a;
        out.add(ObdMessage(ecu, const [])); // placeholder keeps reply order
      case 2: // consecutive frame
        pending[ecu]?.data.addAll(b.skip(1));
      default: // flow control or reserved
        break;
    }
  }
  for (final e in pending.entries) {
    final a = e.value;
    out[a.slot] = ObdMessage(e.key, _take(a.data, 0, a.total));
  }
  return out.where((m) => m.bytes.isNotEmpty).toList();
}

List<ObdMessage> _legacyHeaders(List<String> lines) {
  final out = <ObdMessage>[];
  for (final raw in lines) {
    final s = raw.replaceAll(' ', '').toUpperCase();
    if (!isHex(s) || s.length.isOdd) continue;
    final b = parseHex(s);
    // priority/format, target, source, data..., checksum
    if (b.length < 5) continue;
    out.add(ObdMessage(hexByte(b[2]), b.sublist(3, b.length - 1)));
  }
  return out;
}

List<ObdMessage> _headersOff(List<String> lines) {
  final out = <ObdMessage>[];
  List<int>? multi;
  var total = 0;
  void flush() {
    if (multi != null) out.add(ObdMessage('', _take(multi!, 0, total)));
    multi = null;
  }

  for (var i = 0; i < lines.length; i++) {
    final s = lines[i].replaceAll(' ', '').toUpperCase();
    final colon = s.indexOf(':');
    if (colon >= 0) {
      // "0:490201314734" - a segment of a multi-frame reply
      final seg = s.substring(colon + 1);
      if (multi != null && isHex(seg) && seg.length.isEven) {
        multi!.addAll(parseHex(seg));
      }
      continue;
    }
    if (!isHex(s)) continue;
    final next = i + 1 < lines.length ? lines[i + 1].replaceAll(' ', '') : '';
    if (s.length == 3 && next.startsWith('0:')) {
      // "014" - byte count announcing a multi-frame reply
      flush();
      multi = [];
      total = int.parse(s, radix: 16);
      continue;
    }
    if (s.length.isOdd) continue;
    flush();
    out.add(ObdMessage('', parseHex(s)));
  }
  flush();
  return out.where((m) => m.bytes.isNotEmpty).toList();
}

class _Assembly {
  _Assembly(this.total, this.slot);
  final int total;
  final int slot;
  final data = <int>[];
}

/// Up to [n] bytes from [start]: adapters print CAN padding, or cut it off.
List<int> _take(List<int> b, int start, int n) {
  final end = start + n > b.length ? b.length : start + n;
  return List.unmodifiable(b.sublist(start, end));
}
