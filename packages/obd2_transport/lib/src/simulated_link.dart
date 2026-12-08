import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd2_protocol/obd2_protocol.dart';

import 'link.dart';
import 'simulated_car.dart';

/// An ELM327 emulator plugged into a [SimulatedCar], on CAN at 500 kbaud.
/// Honors echo, spaces and headers, so the same parsing paths run as on a
/// real adapter.
class SimulatedLink extends BaseLink {
  SimulatedLink({
    SimulatedCar? car,
    this.latency = const Duration(milliseconds: 12),
    Duration Function()? clock,
  })  : car = car ?? SimulatedCar(),
        _clock = clock;

  static const adapter = AdapterInfo(
      id: 'demo', name: 'Demo car', kind: LinkKind.demo, likelyObd: true);

  final SimulatedCar car;

  /// Delay before each reply; a real adapter takes 20 to 100 ms.
  final Duration latency;
  final Duration Function()? _clock;
  final _running = Stopwatch();
  final _line = StringBuffer();

  var _echo = true, _spaces = true, _headers = false;
  var _target = '7DF';

  @override
  Stream<AdapterInfo> discover(
          {Duration timeout = const Duration(seconds: 1)}) =>
      Stream.value(adapter);

  @override
  Future<void> open(AdapterInfo adapter) async {
    _running
      ..reset()
      ..start();
    _reset();
    markOpen(adapter);
  }

  @override
  Future<void> close() async {
    _running.stop();
    markClosed();
  }

  /// Simulates the adapter being pulled out of the socket.
  void drop() => reportDropped('demo adapter unplugged');

  void _reset() {
    _echo = true;
    _spaces = true;
    _headers = false;
    _target = '7DF';
  }

  @override
  Future<void> write(Uint8List bytes) async {
    requireOpen();
    for (final b in bytes) {
      if (b != 0x0D) {
        _line.writeCharCode(b);
        continue;
      }
      final cmd = _line.toString().replaceAll(' ', '').toUpperCase();
      _line.clear();
      final echo = _echo ? '$cmd\r' : '';
      final text = '$echo${_answer(cmd)}\r\r>';
      if (latency == Duration.zero) {
        scheduleMicrotask(() => _deliver(text));
      } else {
        Timer(latency, () => _deliver(text));
      }
    }
  }

  void _deliver(String text) {
    if (isOpen) addInput(Uint8List.fromList(latin1.encode(text)));
  }

  String _answer(String cmd) {
    if (cmd.startsWith('AT')) return _at(cmd.substring(2));
    final List<int> req;
    try {
      req = parseHex(cmd);
    } on FormatException {
      return '?';
    }
    final t = _clock?.call() ?? _running.elapsed;
    // A physical address reaches one controller; 7DF reaches them all.
    final replies = {
      if (_target == '7DF' || _target == '7E0') '7E8': car.engineReply(req, t),
      if (_target == '7DF' || _target == '7E1')
        '7E9': car.transmissionReply(req, t),
    }..removeWhere((_, v) => v == null);
    if (!car.ignitionOn) return 'SEARCHING...\rUNABLE TO CONNECT';
    if (replies.isEmpty) return 'NO DATA';
    return [
      for (final e in replies.entries) ..._frames(e.key, e.value!),
    ].join('\r');
  }

  String _at(String c) {
    switch (c) {
      case 'Z' || 'WS' || 'D':
        _reset();
        return '\rELM327 v1.5';
      case 'I':
        return 'ELM327 v1.5';
      case '@1':
        return 'OBD2Tech demo adapter';
      case 'RV':
        return car.ignitionOn ? '14.1V' : '12.3V';
      case 'DPN':
        return 'A6';
      case 'DP':
        return 'AUTO, ISO 15765-4 (CAN 11/500)';
      case 'E0' || 'E1':
        _echo = c == 'E1';
      case 'S0' || 'S1':
        _spaces = c == 'S1';
      case 'H0' || 'H1':
        _headers = c == 'H1';
      case _ when c.startsWith('SH') && c.length == 5:
        _target = c.substring(2);
    }
    return 'OK';
  }

  /// Formats one ECU's message the way an ELM327 prints it.
  List<String> _frames(String ecu, List<int> msg) {
    String fmt(List<int> b) => hexBytes(b, spaced: _spaces);
    final sep = _spaces ? ' ' : '';
    if (msg.length <= 7) {
      if (!_headers) return [fmt(msg)];
      // The transmission controller pads its frames; the engine does not.
      final pad = ecu == '7E9' ? List.filled(7 - msg.length, 0) : const <int>[];
      return [
        '$ecu$sep${fmt([msg.length, ...msg, ...pad])}'
      ];
    }
    final lines = <String>[];
    if (_headers) {
      lines.add('$ecu$sep${fmt([
            0x10 | (msg.length >> 8),
            msg.length & 0xFF,
            ...msg.take(6)
          ])}');
      var seq = 1;
      for (var i = 6; i < msg.length; i += 7, seq++) {
        lines.add(
            '$ecu$sep${fmt([0x20 | (seq & 0x0F), ...msg.skip(i).take(7)])}');
      }
    } else {
      lines.add(msg.length.toRadixString(16).toUpperCase().padLeft(3, '0'));
      lines.add('0:$sep${fmt(msg.take(6).toList())}');
      var seq = 1;
      for (var i = 6; i < msg.length; i += 7, seq++) {
        lines.add('${(seq & 0x0F).toRadixString(16).toUpperCase()}:$sep'
            '${fmt(msg.skip(i).take(7).toList())}');
      }
    }
    return lines;
  }
}
