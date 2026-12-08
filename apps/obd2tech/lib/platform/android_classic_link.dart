import 'dart:async';

import 'package:flutter/services.dart';
import 'package:obd2_transport/obd2_transport.dart';

import 'ble_link.dart' show ensureBluetoothReady;

/// Bluetooth Classic (serial port profile) on Android, through a small
/// Kotlin bridge (`ClassicBridge.kt`) around `BluetoothSocket`. This is what
/// most inexpensive ELM327 adapters speak. The adapter must already be
/// paired in Android's Bluetooth settings.
class AndroidClassicLink extends BaseLink {
  AndroidClassicLink() {
    _eventSub = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (_) {},
    );
  }

  static const _channel = MethodChannel('obd2tech/classic');
  static const _events = EventChannel('obd2tech/classic_events');
  late final StreamSubscription<dynamic> _eventSub;

  void _onEvent(dynamic e) {
    final m = (e as Map).cast<String, Object?>();
    switch (m['event']) {
      case 'data':
        addInput(m['data'] as Uint8List);
      case 'closed':
        reportDropped('${m['reason'] ?? 'Bluetooth connection lost'}');
    }
  }

  LinkException _map(PlatformException e) => LinkException(
    switch (e.code) {
      'permission' => LinkErrorKind.permission,
      'unavailable' => LinkErrorKind.unavailable,
      'notOpen' => LinkErrorKind.notOpen,
      'disconnected' => LinkErrorKind.disconnected,
      _ => LinkErrorKind.io,
    },
    e.message ?? e.code,
    e,
  );

  Future<T> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args) as T;
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  @override
  Stream<AdapterInfo> discover({
    Duration timeout = const Duration(seconds: 1),
  }) async* {
    await ensureBluetoothReady();
    final raw = await _call<List<dynamic>>('bonded');
    for (final e in raw) {
      final m = (e as Map).cast<String, Object?>();
      final name = '${m['name'] ?? m['address']}';
      yield AdapterInfo(
        id: m['address'] as String,
        name: name,
        kind: LinkKind.classic,
        likelyObd: looksLikeObdAdapter(name),
      );
    }
  }

  @override
  Future<void> open(AdapterInfo adapter) async {
    await ensureBluetoothReady();
    await _call<void>('connect', {'address': adapter.id});
    markOpen(adapter);
  }

  @override
  Future<void> write(Uint8List bytes) async {
    requireOpen();
    try {
      await _call<void>('write', {'data': bytes});
    } on LinkException catch (e) {
      if (e.kind == LinkErrorKind.disconnected) reportDropped(e.message);
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    markClosed();
    await _call<void>('close');
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    await _eventSub.cancel();
  }
}
