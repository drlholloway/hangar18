/// The text an ELM327 sends back between a command and its `>` prompt.
library;

/// Conditions the adapter reports in place of (or after) data.
enum ElmError {
  unknownCommand('?'),
  noData('NO DATA'),
  unableToConnect('UNABLE TO CONNECT'),
  busInitError('BUS INIT: ERROR'),
  canError('CAN ERROR'),
  busBusy('BUS BUSY'),
  busError('BUS ERROR'),
  feedbackError('FB ERROR'),
  dataError('DATA ERROR'),
  rxError('RX ERROR'),
  bufferFull('BUFFER FULL'),
  stopped('STOPPED'),
  lowVoltageReset('LV RESET'),
  activityAlert('ACT ALERT'),
  lowPowerAlert('LP ALERT'),
  internalError('ERR');

  const ElmError(this.text);

  /// What the adapter prints.
  final String text;

  /// The car did not answer: ignition off, or the request is unsupported.
  bool get vehicleSilent =>
      this == noData || this == unableToConnect || this == busInitError;
}

/// One reply, cleaned up: echo, nulls, blank lines and progress chatter
/// removed.
class ElmReply {
  const ElmReply(this.lines, this.error);

  /// Parses the raw text received up to (not including) the prompt.
  /// [command] is dropped from the first line if the adapter echoed it.
  factory ElmReply.parse(String raw, {String? command}) {
    final lines = <String>[];
    ElmError? error;
    final cmd = command?.replaceAll(' ', '').toUpperCase();
    var first = true;
    for (var line in raw.replaceAll('\x00', '').split(RegExp(r'[\r\n]+'))) {
      line = line.trim();
      if (line.isEmpty) continue;
      final upper = line.toUpperCase();
      if (first) {
        first = false;
        if (cmd != null && upper.replaceAll(' ', '') == cmd) continue;
      }
      if (upper.startsWith('SEARCHING')) continue;
      if (upper.startsWith('BUS INIT')) {
        if (upper.endsWith('OK')) continue;
        if (upper.contains('ERROR')) {
          error ??= ElmError.busInitError;
          continue;
        }
        // "BUS INIT: ..." with the verdict still to come on a later line.
        continue;
      }
      final e = _classify(upper);
      if (e != null) {
        error ??= e;
        continue;
      }
      lines.add(line);
    }
    return ElmReply(List.unmodifiable(lines), error);
  }

  /// Data lines, verbatim apart from trimming.
  final List<String> lines;

  /// The first error condition seen, if any. Data lines may still be present
  /// (a `<DATA ERROR` after a partial reply, for example).
  final ElmError? error;

  bool get isOk => lines.length == 1 && lines.first.toUpperCase() == 'OK';
  String get text => lines.join('\n');

  static ElmError? _classify(String upper) {
    if (upper == '?') return ElmError.unknownCommand;
    if (upper == 'OK') return null;
    if (upper.startsWith('ERR') && upper.length <= 5) {
      return ElmError.internalError;
    }
    for (final e in ElmError.values) {
      if (e == ElmError.unknownCommand || e == ElmError.internalError) continue;
      // "<DATA ERROR", "<RX ERROR" and "...ERROR" arrive with decoration.
      if (upper.contains(e.text)) return e;
    }
    if (upper == 'ERROR' || upper.endsWith('...ERROR')) {
      return ElmError.busInitError;
    }
    return null;
  }
}

/// The OBD protocol the adapter settled on, from `ATDPN`.
class ObdProtocol {
  const ObdProtocol(this.number, this.automatic);

  /// Parses an `ATDPN` reply such as `A6` (automatic, protocol 6) or `3`.
  static ObdProtocol? parse(String dpn) {
    var s = dpn.trim().toUpperCase();
    if (s.isEmpty) return null;
    var auto = false;
    if (s.length == 2 && s[0] == 'A') {
      auto = true;
      s = s.substring(1);
    }
    if (s.length != 1) return null;
    final n = int.tryParse(s, radix: 16);
    if (n == null || n > 0xC) return null;
    return ObdProtocol(n, auto);
  }

  /// ELM protocol number, 0 (not yet chosen) to 0xC.
  final int number;
  final bool automatic;

  /// ISO 15765-4 CAN (6 to 9), J1939 (A) or a user CAN protocol (B, C).
  bool get isCan => number >= 6;

  String get name => const [
        'Automatic',
        'SAE J1850 PWM',
        'SAE J1850 VPW',
        'ISO 9141-2',
        'ISO 14230-4 KWP (5 baud init)',
        'ISO 14230-4 KWP (fast init)',
        'ISO 15765-4 CAN (11 bit, 500 kbaud)',
        'ISO 15765-4 CAN (29 bit, 500 kbaud)',
        'ISO 15765-4 CAN (11 bit, 250 kbaud)',
        'ISO 15765-4 CAN (29 bit, 250 kbaud)',
        'SAE J1939 CAN',
        'User CAN 1',
        'User CAN 2',
      ][number];

  @override
  String toString() => name;
}
