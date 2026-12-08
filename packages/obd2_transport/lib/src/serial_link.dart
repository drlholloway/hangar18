import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'link.dart';

/// An adapter that shows up as a serial device.
///
/// On macOS a paired Bluetooth Classic adapter appears as
/// `/dev/cu.<name>`; on Linux it is `/dev/rfcomm0` after `rfcomm bind`. USB
/// ELM327 cables are `/dev/cu.usbserial-*`, `/dev/ttyUSB*` or `/dev/ttyACM*`.
///
/// Uses only `dart:io` and the system's `stty`: the port is put in raw mode
/// with a 0.2 s read timeout so the read loop can notice a close.
class SerialLink extends BaseLink {
  SerialLink({this.baud = 38400});

  /// Line speed for USB cables (most are 38400, some 9600 or 115200).
  /// Bluetooth serial ports ignore it.
  final int baud;

  RandomAccessFile? _in;
  RandomAccessFile? _out;
  bool _closing = false;
  Future<void>? _reader;

  static bool get supported => Platform.isMacOS || Platform.isLinux;

  /// Device paths that could be an adapter.
  static List<String> candidatePorts() {
    if (!supported) return const [];
    final dev = Directory('/dev');
    if (!dev.existsSync()) return const [];
    final want = Platform.isMacOS
        ? RegExp(r'^cu\.')
        : RegExp(r'^(rfcomm|ttyUSB|ttyACM)\d+$');
    final skip = RegExp(
        r'Bluetooth-Incoming-Port|debug-console|wlan-debug|-WirelessiAP');
    final names = <String>[];
    try {
      for (final e in dev.listSync(followLinks: false)) {
        final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (want.hasMatch(name) && !skip.hasMatch(name)) names.add(name);
      }
    } on FileSystemException {
      return const [];
    }
    names.sort();
    return [for (final n in names) '/dev/$n'];
  }

  @override
  Stream<AdapterInfo> discover(
      {Duration timeout = const Duration(seconds: 1)}) {
    return Stream.fromIterable([
      for (final path in candidatePorts())
        AdapterInfo(
          id: path,
          name: path.replaceFirst(RegExp(r'^/dev/(cu\.)?'), ''),
          kind: LinkKind.serial,
          likelyObd: looksLikeObdAdapter(path),
        ),
    ]);
  }

  @override
  Future<void> open(AdapterInfo adapter) async {
    if (!supported) {
      throw LinkException(
          LinkErrorKind.unavailable, 'serial ports are not supported here');
    }
    await close();
    final path = adapter.id;
    try {
      // Opening a Bluetooth port makes the system connect to the adapter,
      // which takes a few seconds and fails if it is out of range.
      _in = await File(path).open().timeout(const Duration(seconds: 15),
          onTimeout: () {
        throw LinkException(LinkErrorKind.timeout,
            'opening $path timed out (adapter powered and in range?)');
      });
      // Settings last only while the port is held open, so configure after
      // the first open.
      final stty = await Process.run('stty', [
        Platform.isMacOS ? '-f' : '-F',
        path,
        'raw',
        '-echo',
        'min',
        '0',
        'time',
        '2',
        '$baud',
      ]);
      if (stty.exitCode != 0) {
        throw LinkException(LinkErrorKind.io,
            'could not configure $path: ${'${stty.stderr}'.trim()}');
      }
      _out = await File(path).open(mode: FileMode.writeOnly);
    } on FileSystemException catch (e) {
      await _closeFiles();
      throw LinkException(LinkErrorKind.io,
          'could not open $path: ${e.osError?.message ?? e.message}', e);
    } on LinkException {
      await _closeFiles();
      rethrow;
    }
    _closing = false;
    markOpen(adapter);
    _reader = _readLoop(_in!);
  }

  Future<void> _readLoop(RandomAccessFile f) async {
    try {
      while (!_closing) {
        // Returns empty after the 0.2 s timeout when nothing arrived.
        final chunk = await f.read(256);
        if (chunk.isNotEmpty) addInput(chunk);
      }
    } on FileSystemException catch (e) {
      if (!_closing) {
        reportDropped('serial port lost: ${e.osError?.message ?? e.message}');
        unawaited(_closeFiles());
      }
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {
    requireOpen();
    try {
      await _out!.writeFrom(bytes);
    } on FileSystemException catch (e) {
      final reason = 'serial write failed: ${e.osError?.message ?? e.message}';
      reportDropped(reason);
      throw LinkException(LinkErrorKind.disconnected, reason, e);
    }
  }

  @override
  Future<void> close() async {
    _closing = true;
    markClosed();
    await _reader;
    _reader = null;
    await _closeFiles();
  }

  Future<void> _closeFiles() async {
    final a = _in, b = _out;
    _in = null;
    _out = null;
    for (final f in [a, b]) {
      try {
        await f?.close();
      } catch (_) {}
    }
  }
}
