import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:universal_ble/universal_ble.dart';

/// Where a Bluetooth LE adapter exposes its serial stream. There is no
/// standard, so this is the list of layouts seen in the wild.
class BleSerialProfile {
  const BleSerialProfile(this.service, this.notify, this.write);
  final String service;
  final String notify;
  final String write;

  static const known = [
    // Most ELM327 BLE clones (Vgate, Veepeak, Konnwei, "OBDII")
    BleSerialProfile('fff0', 'fff1', 'fff2'),
    // HM-10 style modules: one characteristic both ways
    BleSerialProfile('ffe0', 'ffe1', 'ffe1'),
    // Vgate iCar Pro, vLinker
    BleSerialProfile('18f0', '2af0', '2af1'),
    BleSerialProfile(
      'e7810a71-73ae-499d-8c15-faa9aef0c3f2',
      'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f',
      'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f',
    ),
    // Microchip transparent UART (OBDLink CX and others)
    BleSerialProfile(
      '49535343-fe7d-4ae5-8fa9-9fafd205e455',
      '49535343-1e4d-4bd9-ba61-23c647249616',
      '49535343-8841-43f4-a8d4-ecbe34729bb3',
    ),
    // Nordic UART service
    BleSerialProfile(
      '6e400001-b5a3-f393-e0a9-e50e24dcca9e',
      '6e400003-b5a3-f393-e0a9-e50e24dcca9e',
      '6e400002-b5a3-f393-e0a9-e50e24dcca9e',
    ),
  ];
}

/// Full lower-case form of a 16-bit or 128-bit UUID.
String fullUuid(String u) {
  final s = u.toLowerCase();
  return s.length == 4 ? '0000$s-0000-1000-8000-00805f9b34fb' : s;
}

/// The characteristics to use on a connected adapter.
typedef BleSerialChoice = ({
  String service,
  String notify,
  String write,
  bool indicate,
  bool withoutResponse,
});

/// Picks the serial characteristics out of [services]: a known layout if one
/// is present, otherwise the first vendor service with something to listen
/// to and something to write to. Null when nothing fits.
BleSerialChoice? chooseSerial(List<BleService> services) {
  BleCharacteristic? find(BleService s, String uuid) {
    for (final c in s.characteristics) {
      if (fullUuid(c.uuid) == fullUuid(uuid)) return c;
    }
    return null;
  }

  bool listens(BleCharacteristic c) =>
      c.properties.contains(CharacteristicProperty.notify) ||
      c.properties.contains(CharacteristicProperty.indicate);
  bool writes(BleCharacteristic c) =>
      c.properties.contains(CharacteristicProperty.write) ||
      c.properties.contains(CharacteristicProperty.writeWithoutResponse);
  BleSerialChoice choice(
    BleService s,
    BleCharacteristic n,
    BleCharacteristic w,
  ) => (
    service: s.uuid,
    notify: n.uuid,
    write: w.uuid,
    indicate: !n.properties.contains(CharacteristicProperty.notify),
    // Acknowledged writes when offered: a dropped command costs a
    // five second timeout, an acknowledgment costs milliseconds.
    withoutResponse: !w.properties.contains(CharacteristicProperty.write),
  );

  for (final p in BleSerialProfile.known) {
    for (final s in services) {
      if (fullUuid(s.uuid) != fullUuid(p.service)) continue;
      final n = find(s, p.notify), w = find(s, p.write);
      if (n != null && w != null && listens(n) && writes(w)) {
        return choice(s, n, w);
      }
    }
  }
  for (final s in services) {
    // Skip the standard housekeeping services (GAP, GATT, device info...).
    final u = fullUuid(s.uuid);
    if (u.startsWith('000018') && u.endsWith('-0000-1000-8000-00805f9b34fb')) {
      continue;
    }
    final n = s.characteristics.where(listens).firstOrNull;
    final w = s.characteristics.where(writes).firstOrNull;
    if (n != null && w != null) return choice(s, n, w);
  }
  return null;
}

/// Asks for the Bluetooth permissions (Android 12+ shows a dialog once).
/// Throws [LinkException] when Bluetooth cannot be used.
Future<void> ensureBluetoothReady() async {
  try {
    if (Platform.isAndroid && !await UniversalBle.hasPermissions()) {
      await UniversalBle.requestPermissions();
    }
  } catch (e) {
    throw LinkException(
      LinkErrorKind.permission,
      'Bluetooth permission was not granted',
      e,
    );
  }
  final state = await UniversalBle.getBluetoothAvailabilityState();
  switch (state) {
    case AvailabilityState.poweredOff:
      throw LinkException(LinkErrorKind.unavailable, 'Bluetooth is turned off');
    case AvailabilityState.unauthorized:
      throw LinkException(
        LinkErrorKind.permission,
        'This app is not allowed to use Bluetooth; allow it in system settings',
      );
    case AvailabilityState.unsupported:
      throw LinkException(
        LinkErrorKind.unavailable,
        'This device has no Bluetooth LE',
      );
    default:
      break;
  }
}

/// Bluetooth Low Energy adapters, through the universal_ble plugin.
class BleLink extends BaseLink {
  BleSerialChoice? _serial;
  StreamSubscription<Uint8List>? _valueSub;
  StreamSubscription<bool>? _connSub;

  @override
  Stream<AdapterInfo> discover({
    Duration timeout = const Duration(seconds: 6),
  }) {
    final out = StreamController<AdapterInfo>();
    StreamSubscription<BleDevice>? sub;
    Timer? timer;
    Future<void> stop() async {
      timer?.cancel();
      await sub?.cancel();
      try {
        await UniversalBle.stopScan();
      } catch (_) {}
      if (!out.isClosed) await out.close();
    }

    out.onCancel = stop;
    () async {
      try {
        await ensureBluetoothReady();
        final seen = <String>{};
        sub = UniversalBle.scanStream.listen((d) {
          final name = d.name?.trim() ?? '';
          // Nameless advertisers are beacons and earbuds, not adapters.
          if (name.isEmpty || !seen.add(d.deviceId)) return;
          out.add(
            AdapterInfo(
              id: d.deviceId,
              name: name,
              kind: LinkKind.ble,
              rssi: d.rssi,
              likelyObd: looksLikeObdAdapter(name),
            ),
          );
        });
        await UniversalBle.startScan(
          platformConfig: PlatformConfig(
            android: AndroidOptions(requestLocationPermission: false),
          ),
        );
        timer = Timer(timeout, stop);
      } catch (e) {
        out.addError(
          e is LinkException
              ? e
              : LinkException(
                  LinkErrorKind.unavailable,
                  'Bluetooth scan failed: $e',
                  e,
                ),
        );
        await stop();
      }
    }();
    return out.stream;
  }

  @override
  Future<void> open(AdapterInfo adapter) async {
    await close();
    final id = adapter.id;
    try {
      await ensureBluetoothReady();
      try {
        await UniversalBle.stopScan();
      } catch (_) {}
      await UniversalBle.connect(id, timeout: const Duration(seconds: 15));
      final services = await UniversalBle.discoverServices(id);
      final serial = chooseSerial(services);
      if (serial == null) {
        throw LinkException(
          LinkErrorKind.unavailable,
          '${adapter.name} has no serial service this app recognizes',
        );
      }
      _valueSub = UniversalBle.characteristicValueStream(
        id,
        serial.notify,
        serviceId: serial.service,
      ).listen(addInput);
      if (serial.indicate) {
        await UniversalBle.subscribeIndications(
          id,
          serial.service,
          serial.notify,
        );
      } else {
        await UniversalBle.subscribeNotifications(
          id,
          serial.service,
          serial.notify,
        );
      }
      _serial = serial;
      markOpen(adapter);
      _connSub = UniversalBle.connectionStream(id).listen((connected) {
        if (!connected) {
          _cleanUp();
          reportDropped('Bluetooth connection to ${adapter.name} lost');
        }
      });
    } on LinkException {
      await _abandon(id);
      rethrow;
    } catch (e) {
      await _abandon(id);
      debugPrint('BLE open failed: $e');
      throw LinkException(
        LinkErrorKind.io,
        'Could not connect to ${adapter.name}: ${_describe(e)}',
        e,
      );
    }
  }

  String _describe(Object e) =>
      e is UniversalBleException ? e.message : e.toString();

  Future<void> _abandon(String id) async {
    _cleanUp();
    try {
      await UniversalBle.disconnect(id);
    } catch (_) {}
  }

  void _cleanUp() {
    _valueSub?.cancel();
    _connSub?.cancel();
    _valueSub = null;
    _connSub = null;
    _serial = null;
  }

  @override
  Future<void> write(Uint8List bytes) async {
    requireOpen();
    final s = _serial!;
    final id = openAdapter!.id;
    try {
      // 20 bytes fits the smallest ATT payload; commands are shorter anyway.
      for (var i = 0; i < bytes.length; i += 20) {
        final end = i + 20 > bytes.length ? bytes.length : i + 20;
        await UniversalBle.write(
          id,
          s.service,
          s.write,
          Uint8List.sublistView(bytes, i, end),
          withoutResponse: s.withoutResponse,
        );
      }
    } catch (e) {
      throw LinkException(
        LinkErrorKind.io,
        'Bluetooth write failed: ${_describe(e)}',
        e,
      );
    }
  }

  @override
  Future<void> close() async {
    final a = openAdapter;
    markClosed();
    _cleanUp();
    if (a != null) {
      try {
        await UniversalBle.disconnect(a.id);
      } catch (_) {}
    }
  }
}
