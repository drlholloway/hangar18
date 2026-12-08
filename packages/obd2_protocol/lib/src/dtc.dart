/// Diagnostic trouble codes.
library;

import 'hex.dart';

/// Which list a code was read from.
enum DtcKind {
  /// Service 03: confirmed codes, the ones that light the MIL.
  stored(0x03),

  /// Service 07: seen during the current or last drive cycle, not yet
  /// confirmed.
  pending(0x07),

  /// Service 0A: confirmed codes that only the car itself can clear.
  permanent(0x0A);

  const DtcKind(this.service);
  final int service;
}

/// Two bytes to the familiar form: `0x03 0x01` is `P0301`.
String dtcFromBytes(int a, int b) {
  const letters = ['P', 'C', 'B', 'U'];
  return '${letters[a >> 6]}${(a >> 4) & 0x3}'
      '${(a & 0x0F).toRadixString(16).toUpperCase()}${hexByte(b)}';
}
