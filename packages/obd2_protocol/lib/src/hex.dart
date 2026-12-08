/// Hex helpers shared by the parsers.
library;

final _hexOnly = RegExp(r'^[0-9A-Fa-f]*$');

bool isHex(String s) => _hexOnly.hasMatch(s);

/// Two uppercase hex digits.
String hexByte(int b) => b.toRadixString(16).toUpperCase().padLeft(2, '0');

/// `[0x41, 0x0C]` to `410C`, or `41 0C` with [spaced].
String hexBytes(Iterable<int> bytes, {bool spaced = false}) =>
    bytes.map(hexByte).join(spaced ? ' ' : '');

/// Parses an even-length hex string. Throws [FormatException] otherwise.
List<int> parseHex(String s) {
  final t = s.replaceAll(' ', '');
  if (t.length.isOdd || !isHex(t)) {
    throw FormatException('not a whole number of hex bytes', s);
  }
  return [
    for (var i = 0; i < t.length; i += 2)
      int.parse(t.substring(i, i + 2), radix: 16),
  ];
}
