import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

/// How an adapter is reached.
enum LinkKind {
  /// Bluetooth Low Energy (GATT serial service).
  ble('Bluetooth LE'),

  /// Bluetooth Classic serial port profile, Android.
  classic('Bluetooth'),

  /// A serial device: a paired Bluetooth Classic adapter on macOS or Linux,
  /// or a USB ELM327 cable.
  serial('Serial port'),

  /// The simulated car.
  demo('Demo');

  const LinkKind(this.label);
  final String label;
}

/// An adapter that could be connected to.
class AdapterInfo {
  const AdapterInfo({
    required this.id,
    required this.name,
    required this.kind,
    this.rssi,
    this.likelyObd = false,
  });

  /// Platform handle: BLE device id, Bluetooth address, device path.
  final String id;
  final String name;
  final LinkKind kind;
  final int? rssi;

  /// The name looks like an OBD adapter; used to sort the list.
  final bool likelyObd;

  @override
  bool operator ==(Object other) =>
      other is AdapterInfo && other.id == id && other.kind == kind;
  @override
  int get hashCode => Object.hash(id, kind);
  @override
  String toString() => 'AdapterInfo(${kind.name} $name $id)';
}

final _obdName = RegExp(
    r'obd|elm|vlink|vgate|veepeak|konnwei|kiwi|carista|icar|viecar|v-?link|scan|android-vlink|panlong|bafx',
    caseSensitive: false);

/// Whether [name] looks like an OBD adapter's advertised name.
bool looksLikeObdAdapter(String name) => _obdName.hasMatch(name);

enum LinkErrorKind {
  notOpen,
  timeout,
  disconnected,
  io,
  permission,
  unavailable
}

class LinkException implements Exception {
  LinkException(this.kind, this.message, [this.cause]);
  final LinkErrorKind kind;
  final String message;
  final Object? cause;

  @override
  String toString() => 'LinkException(${kind.name}): $message';
}

/// A two-way byte pipe to one ELM327 adapter.
abstract class ObdLink {
  /// Adapters this link can see, as they are found. The stream closes when
  /// the search ends ([timeout] bounds it for radio scans).
  Stream<AdapterInfo> discover({Duration timeout});

  Future<void> open(AdapterInfo adapter);
  Future<void> close();
  bool get isOpen;
  AdapterInfo? get openAdapter;

  /// Bytes from the adapter, in order, chunked however they arrived.
  Stream<Uint8List> get input;

  /// Fires with a reason when an open link drops without [close] being
  /// called: adapter unplugged, out of range, car battery disconnected.
  Stream<String> get dropped;

  Future<void> write(Uint8List bytes);

  /// Release resources; the link cannot be reused afterwards.
  Future<void> dispose();
}

/// Bookkeeping shared by concrete links.
abstract class BaseLink implements ObdLink {
  final _input = StreamController<Uint8List>.broadcast();
  final _dropped = StreamController<String>.broadcast();
  AdapterInfo? _open;

  @override
  Stream<Uint8List> get input => _input.stream;
  @override
  Stream<String> get dropped => _dropped.stream;
  @override
  AdapterInfo? get openAdapter => _open;
  @override
  bool get isOpen => _open != null;

  @protected
  void markOpen(AdapterInfo a) => _open = a;
  @protected
  void markClosed() => _open = null;

  @protected
  void addInput(Uint8List bytes) {
    if (!_input.isClosed && bytes.isNotEmpty) _input.add(bytes);
  }

  /// The link went away on its own.
  @protected
  void reportDropped(String reason) {
    if (_open == null) return;
    _open = null;
    if (!_dropped.isClosed) _dropped.add(reason);
  }

  @protected
  void requireOpen() {
    if (!isOpen) throw LinkException(LinkErrorKind.notOpen, 'not connected');
  }

  @override
  @mustCallSuper
  Future<void> dispose() async {
    if (isOpen) {
      try {
        await close();
      } catch (_) {}
    }
    unawaited(_input.close());
    unawaited(_dropped.close());
  }
}

/// Several links behind one: discovery merges them and [open] goes to the
/// link that matches the adapter's kind.
class MultiLink implements ObdLink {
  MultiLink(Map<LinkKind, ObdLink> links) : _links = Map.of(links) {
    for (final l in _links.values) {
      _subs.add(l.input.listen(_input.add));
      _subs.add(l.dropped.listen((r) {
        _active = null;
        _dropped.add(r);
      }));
    }
  }

  final Map<LinkKind, ObdLink> _links;
  final _subs = <StreamSubscription<Object>>[];
  final _input = StreamController<Uint8List>.broadcast();
  final _dropped = StreamController<String>.broadcast();
  ObdLink? _active;

  /// Problems individual links reported during the last [discover], by kind
  /// (Bluetooth off, permission denied).
  final Map<LinkKind, String> discoveryErrors = {};

  @override
  Stream<AdapterInfo> discover(
      {Duration timeout = const Duration(seconds: 6)}) {
    discoveryErrors.clear();
    final out = StreamController<AdapterInfo>();
    var open = _links.length;
    if (open == 0) out.close();
    for (final e in _links.entries) {
      e.value.discover(timeout: timeout).listen(
        out.add,
        onError: (Object err) {
          discoveryErrors[e.key] =
              err is LinkException ? err.message : err.toString();
        },
        onDone: () {
          if (--open == 0) out.close();
        },
        cancelOnError: false,
      );
    }
    return out.stream;
  }

  @override
  Future<void> open(AdapterInfo adapter) async {
    final link = _links[adapter.kind];
    if (link == null) {
      throw LinkException(LinkErrorKind.unavailable,
          '${adapter.kind.label} is not available on this device');
    }
    await close();
    await link.open(adapter);
    _active = link;
  }

  @override
  Future<void> close() async {
    final l = _active;
    _active = null;
    await l?.close();
  }

  @override
  bool get isOpen => _active?.isOpen ?? false;
  @override
  AdapterInfo? get openAdapter => _active?.openAdapter;
  @override
  Stream<Uint8List> get input => _input.stream;
  @override
  Stream<String> get dropped => _dropped.stream;

  @override
  Future<void> write(Uint8List bytes) {
    final l = _active;
    if (l == null) throw LinkException(LinkErrorKind.notOpen, 'not connected');
    return l.write(bytes);
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    for (final l in _links.values) {
      await l.dispose();
    }
    unawaited(_input.close());
    unawaited(_dropped.close());
  }
}
