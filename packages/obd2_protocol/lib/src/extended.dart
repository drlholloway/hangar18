/// Manufacturer-specific values, read with UDS service 22
/// (ReadDataByIdentifier). Which identifiers exist, which module answers
/// and how the bytes scale differ by make, so these are data, not code: a
/// JSON file the user (or Claude) writes for their car.
library;

import 'dart:convert';

import 'hex.dart';
import 'pids.dart';

class ExtendedPid {
  const ExtendedPid({
    required this.key,
    required this.label,
    required this.did,
    this.unit = '',
    this.header,
    this.offset = 0,
    this.length = 1,
    this.signed = false,
    this.scale = 1,
    this.add = 0,
    this.decimals = 1,
    this.mask,
    this.values,
  });

  /// Signal key in logs; must not collide with a standard one.
  final String key;
  final String label;
  final String unit;

  /// The CAN identifier to address: three hex digits on 11-bit CAN (`7E0`
  /// engine, `7E1` transmission...), eight on 29-bit (`18DA10F1`), or null
  /// to ask every module at once.
  final String? header;

  /// True when [header] is a 29-bit identifier.
  bool get extendedAddress => header?.length == 8;

  /// What to send before the request so that only [header] is asked.
  List<String> get addressCommands => switch (header) {
        null => const [],
        final h when h.length == 8 => [
            'ATCP${h.substring(0, 2)}',
            'ATSH${h.substring(2)}',
          ],
        final h => ['ATSH$h'],
      };

  /// What to send afterwards to go back to asking every module.
  static List<String> restoreCommands({required bool extendedAddress}) =>
      extendedAddress ? const ['ATCP18', 'ATSHDB33F1'] : const ['ATSH7DF'];

  /// The two-byte data identifier.
  final int did;

  /// Where the value sits in the reply's data, and how wide it is (1 to 4
  /// bytes, big-endian).
  final int offset;
  final int length;
  final bool signed;

  /// value = raw * [scale] + [add]
  final double scale;
  final double add;
  final int decimals;

  /// Bits of the raw value to keep; the result is shifted down so the
  /// lowest kept bit is bit 0. Null keeps them all.
  final int? mask;

  /// Names for raw values (after [mask]): a switch, a mode, a gear. When
  /// set, the signal is text instead of a number.
  final Map<int, String>? values;

  String get request => '22${hexByte(did >> 8)}${hexByte(did & 0xFF)}';

  /// How the log describes where the value came from.
  String get source => header == null ? request : '$request@$header';

  SignalDef get signal => SignalDef(key, label, unit, decimals: decimals);

  int? _raw(List<int> data) {
    if (data.length < offset + length) return null;
    var raw = 0;
    for (var i = 0; i < length; i++) {
      raw = (raw << 8) | data[offset + i];
    }
    final m = mask;
    if (m != null && m != 0) {
      raw = (raw & m) >> (m & -m).bitLength - 1;
    } else if (signed) {
      raw = raw.toSigned(length * 8);
    }
    return raw;
  }

  /// The number from the data bytes after the identifier, or null when the
  /// reply is too short.
  double? decode(List<int> data) {
    final raw = _raw(data);
    if (raw == null) return null;
    return double.parse((raw * scale + add).toStringAsFixed(4));
  }

  /// What goes in the log: the name of the raw value when [values] is set
  /// (`unknown (5)` for one that has no name), otherwise the number.
  Object? value(List<int> data) {
    final names = values;
    if (names == null) return decode(data);
    final raw = _raw(data);
    if (raw == null) return null;
    return names[raw] ?? 'unknown ($raw)';
  }

  /// Parses a definitions file:
  ///
  /// ```json
  /// {"pids": [
  ///   {"key": "trans_temp_c", "label": "Transmission fluid temperature",
  ///    "unit": "°C", "header": "7E1", "did": "1940",
  ///    "offset": 0, "length": 1, "scale": 1, "add": -40},
  ///   {"key": "brake_switch", "label": "Brake switch", "header": "7E0",
  ///    "did": "1121", "bit": 3, "values": {"0": "off", "1": "on"}}
  /// ]}
  /// ```
  ///
  /// `bit` picks one bit (0 is the lowest) and `mask` (hex) several;
  /// `values` names raw values and makes the signal text.
  ///
  /// Throws [FormatException] naming the entry and the problem.
  static List<ExtendedPid> parseJson(String text) {
    final Object? root;
    try {
      root = jsonDecode(text);
    } on FormatException catch (e) {
      throw FormatException('not valid JSON: ${e.message}');
    }
    final list = root is Map ? root['pids'] : root;
    if (list is! List) {
      throw const FormatException('expected {"pids": [...]}');
    }
    final out = <ExtendedPid>[];
    final keys = <String>{};
    for (final (i, e) in list.indexed) {
      Never bad(String why) => throw FormatException('entry ${i + 1}: $why');
      if (e is! Map) bad('is not an object');
      final key = e['key'];
      if (key is! String || !RegExp(r'^[a-z][a-z0-9_]{1,39}$').hasMatch(key)) {
        bad('"key" must be lower-case letters, digits and underscores');
      }
      if (signalTable.containsKey(key)) {
        bad('"$key" is already a standard signal');
      }
      if (!keys.add(key)) bad('"$key" appears twice');
      final didText = '${e['did'] ?? ''}'.toUpperCase();
      if (!RegExp(r'^[0-9A-F]{4}$').hasMatch(didText)) {
        bad('"did" must be four hex digits, like "1940"');
      }
      final header = (e['header'] as Object?)?.toString().toUpperCase();
      if (header != null &&
          !RegExp(r'^([0-7][0-9A-F]{2}|[01][0-9A-F]{7})$').hasMatch(header)) {
        bad('"header" must be three hex digits, like "7E0", or eight for '
            '29-bit CAN, like "18DA10F1"');
      }
      num number(String name, num fallback) {
        final v = e[name];
        if (v == null) return fallback;
        if (v is! num) bad('"$name" must be a number');
        return v;
      }

      final length = number('length', 1).toInt();
      final offset = number('offset', 0).toInt();
      if (length < 1 || length > 4) bad('"length" must be 1 to 4');
      if (offset < 0 || offset > 64) bad('"offset" is out of range');
      int? mask;
      if (e['bit'] != null && e['mask'] != null) {
        bad('give "bit" or "mask", not both');
      }
      if (e['bit'] != null) {
        final bit = number('bit', 0).toInt();
        if (bit < 0 || bit >= length * 8) {
          bad('"bit" must be 0 to ${length * 8 - 1}');
        }
        mask = 1 << bit;
      } else if (e['mask'] != null) {
        mask = int.tryParse('${e['mask']}', radix: 16);
        if (mask == null || mask <= 0 || mask >= 1 << (length * 8)) {
          bad('"mask" must be hex that fits in $length byte(s), like "0F"');
        }
      }
      Map<int, String>? names;
      final rawNames = e['values'];
      if (rawNames != null) {
        if (rawNames is! Map || rawNames.isEmpty) {
          bad('"values" must be an object like {"0": "off", "1": "on"}');
        }
        names = {};
        for (final n in rawNames.entries) {
          final k = int.tryParse('${n.key}');
          if (k == null) bad('"values" keys must be whole numbers');
          names[k] = '${n.value}';
        }
      }
      out.add(ExtendedPid(
        key: key,
        label: '${e['label'] ?? key}',
        unit: '${e['unit'] ?? ''}',
        header: header,
        did: int.parse(didText, radix: 16),
        offset: offset,
        length: length,
        signed: e['signed'] == true,
        scale: number('scale', 1).toDouble(),
        add: number('add', 0).toDouble(),
        decimals: number('decimals', 1).toInt().clamp(0, 4),
        mask: mask,
        values: names,
      ));
    }
    return out;
  }
}
