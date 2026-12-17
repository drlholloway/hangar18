import 'dart:async';

import 'package:obd2_device/obd2_device.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:test/test.dart';

Future<void> until(ObdController c, bool Function(ObdStatus) test) async {
  if (test(c.status)) return;
  await c.statusStream.firstWhere(test).timeout(const Duration(seconds: 10));
}

void main() {
  late SimulatedLink link;
  late ObdController c;
  late MemoryLogSink sink;

  setUp(() {
    link = SimulatedLink(latency: Duration.zero);
    c = ObdController(link,
        appName: 'test 1.0',
        platform: 'test',
        dtcInterval: const Duration(milliseconds: 50),
        retryInterval: const Duration(milliseconds: 20));
    sink = MemoryLogSink();
  });

  tearDown(() => c.dispose());

  test('a full session against the simulated car', () async {
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    expect(c.status.elmVersion, 'ELM327 v1.5');
    expect(c.status.protocol!.isCan, isTrue);
    expect(c.status.vin, SimulatedCar.vin);
    expect(c.status.ecus, ['7E8', '7E9']);
    expect(c.status.supportedPids, containsAll([0x0C, 0x0D, 0x42]));
    expect(c.status.dtcs[DtcKind.stored], {'P0171'});
    expect(c.status.dtcs[DtcKind.permanent], isEmpty);
    expect(c.status.freezeDtc, 'P0171');

    // Let it poll for a while, then mark a moment and stop.
    await c.valueStream.where((v) => v.containsKey('rpm')).take(5).last;
    c.addNote('  hesitation  ');
    await c.valueStream.where((v) => v.containsKey('coolant_c')).first;
    await c.disconnect();

    expect(c.status.phase, Phase.disconnected);
    expect(link.isOpen, isFalse);
    expect(sink.closed, isTrue);
    expect(c.values['rpm']!.number, greaterThan(500));
    expect(c.values['adapter_v']!.number, 14.1);

    final r = sink.records;
    expect(r.first, isA<HeaderRecord>());
    expect((r.first as HeaderRecord).app, 'test 1.0');
    expect(r.last, isA<EndRecord>());
    expect((r.last as EndRecord).reason, 'disconnected by user');
    expect(sink.of<NoteRecord>().single.text, 'hesitation');
    expect(sink.of<SignalsRecord>().single.defs['rpm']!.unit, 'rpm');
    expect(sink.of<FreezeRecord>().single.values, contains('rpm'));
    expect(sink.of<DtcRecord>().map((d) => d.kind),
        containsAll(['stored', 'pending', 'permanent']));
    final info = {for (final i in sink.of<InfoRecord>()) i.key: i.value};
    expect(info['vin'], SimulatedCar.vin);
    expect(info['headers'], true);
    expect(info['protocol_number'], '6');
    // Setup is in the log too, raw.
    final tx = sink.of<QueryRecord>().map((q) => q.tx).toList();
    expect(tx.take(3), ['ATZ', 'ATE0', 'ATL0']);
    expect(tx, containsAll(['0100', '0902', '03', '07', '0A', '010C']));
    final rpm = sink.of<QueryRecord>().lastWhere((q) => q.tx == '010C');
    expect(rpm.rx.single, startsWith('7E8'));
    expect(rpm.values['rpm'], isA<num>());
    // Times never go backwards.
    for (var i = 1; i < r.length; i++) {
      expect(r[i].ms, greaterThanOrEqualTo(r[i - 1].ms));
    }
    // The log survives a round trip through text.
    final back = SessionLog.parse(SessionLog(r).toText());
    expect(back.records.length, r.length);
    expect(back.info('vin'), SimulatedCar.vin);
  });

  test('nothing that changes the car is ever sent', () async {
    final sent = <String>[];
    c.exchanges.listen((q) => sent.add(q.tx));
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    await c.valueStream.take(40).last;
    await c.disconnect();
    for (final cmd in sent.where((s) => !s.startsWith('AT'))) {
      expect(
          readOnlyServices, contains(int.parse(cmd.substring(0, 2), radix: 16)),
          reason: cmd);
    }
  });

  test('waits for the ignition, then carries on', () async {
    link.car.ignitionOn = false;
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.waitingForVehicle);
    expect(c.values['adapter_v']!.number, 12.3);
    link.car.ignitionOn = true;
    await until(c, (s) => s.phase == Phase.logging);
    expect(c.status.vin, SimulatedCar.vin);
  });

  test('goes back to waiting when the engine is switched off', () async {
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    link.car.ignitionOn = false;
    await until(c, (s) => s.phase == Phase.waitingForVehicle);
    expect(sink.of<EventRecord>().map((e) => e.text),
        contains('the car stopped answering'));
    // Nothing was dropped from the schedule because of it.
    expect(
        sink.of<EventRecord>().where((e) => e.text.contains('stopped asking')),
        isEmpty);
    link.car.ignitionOn = true;
    await until(c, (s) => s.phase == Phase.logging);
  });

  test('ends the session and closes the log when the adapter is pulled',
      () async {
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    link.drop();
    await until(c, (s) => s.phase == Phase.disconnected);
    expect(c.status.message, isNotNull);
    expect(sink.closed, isTrue);
    expect(sink.records.last, isA<EndRecord>());
  });

  test('a PID the car promises but never answers is dropped', () async {
    // Scripted car: supports 0C and 0D, answers only 0C.
    final scripted = ScriptedLink((cmd) => switch (cmd) {
          'ATZ' => 'ELM327 v2.1',
          'ATDPN' => 'A6',
          'ATRV' => '13.8V',
          '0100' => '7E806410000180000',
          '010C' => '7E804410C1AF8',
          '010D' => 'NO DATA',
          _ when cmd.startsWith('AT') => 'OK',
          _ => 'NO DATA',
        });
    final c2 = ObdController(scripted);
    final s2 = MemoryLogSink();
    await c2.connect(ScriptedLink.adapter, sink: s2);
    await c2.exchanges.where((q) => q.tx == '010C').take(12).last;
    await c2.disconnect();
    expect(s2.of<EventRecord>().map((e) => e.text),
        contains(startsWith('stopped asking for PID 0D')));
    expect(c2.status.phase, Phase.disconnected);
    await c2.dispose();
  });

  test('skips excluded PIDs and honors fast-only, live', () async {
    c
      ..excludedPids = {0x0C}
      ..fastOnly = true;
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    final polled = <String>[];
    final sub = c.exchanges.listen((q) => polled.add(q.tx));
    await c.exchanges.take(60).last;
    // rpm (0C) is excluded; coolant (05) is slow, so fast-only drops it.
    expect(polled, isNot(contains('010C')));
    expect(polled, isNot(contains('0105')));
    expect(polled, containsAll(['010D', '0111', 'ATRV']));
    // The snapshot still read both once.
    expect(
        sink.of<QueryRecord>().map((q) => q.tx), containsAll(['010C', '0105']));
    expect(sink.of<EventRecord>().map((e) => e.text),
        contains('polling: fast signals only, skipping 0C'));

    // Changing the plan mid-session takes effect on the next cycle.
    polled.clear();
    c
      ..excludedPids = {}
      ..fastOnly = false;
    await c.exchanges.where((q) => q.tx == '0105').first;
    expect(polled, contains('010C'));
    expect(sink.of<EventRecord>().map((e) => e.text),
        contains('polling: everything supported'));
    await sub.cancel();
  });

  test('marks are published as they are added', () async {
    await c.connect(SimulatedLink.adapter, sink: sink);
    final note = c.notes.first;
    c.addNote('Noise');
    expect((await note).text, 'Noise');
  });

  test('connect fails cleanly when the link cannot open', () async {
    final multi = MultiLink({LinkKind.demo: link});
    final c3 = ObdController(multi);
    await expectLater(
        c3.connect(const AdapterInfo(id: 'x', name: 'x', kind: LinkKind.ble),
            sink: sink),
        throwsA(isA<LinkException>()));
    expect(c3.status.phase, Phase.disconnected);
    expect(c3.status.message, contains('not available'));
    expect(sink.closed, isTrue);
    await c3.dispose();
  });

  test('clearing codes: asked for, done between requests, read back', () async {
    expect(await c.clearCodes(), contains('connected'));
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    expect(c.status.dtcs[DtcKind.stored], {'P0171'});
    expect(await c.clearCodes(), isNull);
    expect(c.status.dtcs[DtcKind.stored], isEmpty);
    expect(c.status.freezeDtc, isNull);
    await c.disconnect();
    expect(sink.of<QueryRecord>().where((q) => q.tx == '04').single.rx,
        ['7E80144']);
    final events = sink.of<EventRecord>().map((e) => e.text).toList();
    expect(
        events,
        containsAllInOrder(
            ["clearing codes at the user's request", 'codes cleared']));
    // The log keeps what was there before and shows the empty list after.
    final stored =
        sink.of<DtcRecord>().where((d) => d.kind == 'stored').toList();
    expect(stored.first.codes['7E8'], ['P0171']);
    expect(stored.last.codes['7E8'], isEmpty);
  });

  test('several PIDs per request, with the same values in the log', () async {
    c.groupRequests = true;
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    await c.valueStream.where((v) => v.containsKey('rpm')).take(4).last;
    await c.disconnect();
    final grouped = sink
        .of<QueryRecord>()
        .where((q) => q.tx.startsWith('01') && q.tx.length > 4)
        .toList();
    expect(grouped, isNotEmpty);
    expect(grouped.first.tx.length, lessThanOrEqualTo(14));
    expect(grouped.first.values.keys, contains('rpm'));
    expect(grouped.first.values.length, greaterThan(2));
    // Old logs and new decode the same way from the raw lines.
    expect(redecodeQuery(grouped.first, can: true, headers: true),
        grouped.first.values);
    expect(sink.of<EventRecord>().map((e) => e.text),
        contains('polling: several PIDs per request'));
  });

  test('a car that ignores grouped requests falls back to single ones',
      () async {
    final scripted = ScriptedLink((cmd) {
      if (cmd.startsWith('AT')) {
        return switch (cmd) {
          'ATZ' => 'ELM327 v1.5',
          'ATDPN' => 'A6',
          'ATRV' => '12.6V',
          _ => 'OK',
        };
      }
      return switch (cmd) {
        '0100' => '7E8 06 41 00 08 18 00 00',
        '010C' => '7E8 04 41 0C 1A F8',
        '010D' => '7E8 03 41 0D 32',
        '0105' => '7E8 03 41 05 7B',
        _ => 'NO DATA',
      };
    });
    final c2 = ObdController(scripted,
        dtcInterval: const Duration(hours: 1),
        retryInterval: const Duration(milliseconds: 20))
      ..groupRequests = true;
    addTearDown(c2.dispose);
    final log = MemoryLogSink();
    await c2.connect(ScriptedLink.adapter, sink: log);
    await until(c2, (s) => s.phase == Phase.logging);
    await c2.valueStream.where((v) => v.containsKey('rpm')).take(3).last;
    await c2.disconnect();
    expect(log.of<QueryRecord>().where((q) => q.tx == '010C0D').length, 2);
    expect(
        log.of<EventRecord>().map((e) => e.text),
        contains('this car does not answer several PIDs in one request; '
            'asking one at a time'));
    expect(c2.values['speed_kmh']!.number, 50);
  });

  test('on 29-bit CAN a module is addressed with ATCP and ATSH', () async {
    final scripted = ScriptedLink((cmd) {
      if (cmd.startsWith('AT')) {
        return switch (cmd) {
          'ATZ' => 'ELM327 v1.5',
          'ATDPN' => 'A7',
          'ATRV' => '12.6V',
          _ => 'OK',
        };
      }
      return switch (cmd) {
        '0100' => '18DAF110 06 41 00 00 18 00 00',
        '010C' => '18DAF110 04 41 0C 1A F8',
        '010D' => '18DAF110 03 41 0D 32',
        '221940' => '18DAF110 04 62 19 40 02',
        _ => 'NO DATA',
      };
    });
    final c2 = ObdController(scripted,
        dtcInterval: const Duration(hours: 1),
        retryInterval: const Duration(milliseconds: 20))
      ..extendedPids = ExtendedPid.parseJson('''
        [{"key": "mode", "did": "1940", "header": "18DA10F1",
          "values": {"2": "sport"}},
         {"key": "eleven", "did": "1940", "header": "7E0"}]''');
    addTearDown(c2.dispose);
    final log = MemoryLogSink();
    await c2.connect(ScriptedLink.adapter, sink: log);
    await until(c2, (s) => s.phase == Phase.logging);
    await c2.valueStream.where((v) => v.containsKey('mode')).first;
    await c2.disconnect();
    expect(c2.values['mode']!.value, 'sport');
    final tx = log.of<QueryRecord>().map((q) => q.tx).toList();
    final at = tx.indexOf('ATCP18');
    expect(tx.sublist(at, at + 5),
        ['ATCP18', 'ATSHDA10F1', '221940', 'ATCP18', 'ATSHDB33F1']);
    // The definition for an 11-bit module does not fit this car.
    expect(tx, isNot(contains('ATSH7E0')));
    expect(log.of<EventRecord>().map((e) => e.text),
        contains(startsWith('manufacturer data: skipped 1')));
  });

  test('the VIN is known before the car-specific settings are used', () async {
    c
      ..carName = 'Demo'
      ..onVin = (vin) async {
        expect(vin, SimulatedCar.vin);
        // What a garage does: this car's definitions, just in time.
        c.extendedPids = [SimulatedCar.demoExtended];
      };
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    await c.disconnect();
    expect(c.values['demo_oil_c']!.number, greaterThan(0));
    final log = SessionLog(sink.records);
    expect(log.info('car'), 'Demo');
  });

  test('manufacturer-specific values are read and the address restored',
      () async {
    c.extendedPids = [
      SimulatedCar.demoExtended,
      const ExtendedPid(key: 'nobody_home', label: 'Unknown', did: 0x9999),
    ];
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    await c.valueStream.where((v) => v.containsKey('demo_oil_c')).take(2).last;
    await c.valueStream.where((v) => v.containsKey('speed_kmh')).first;
    await until(
        c,
        (_) => sink
            .of<EventRecord>()
            .any((e) => e.text.startsWith('stopped asking for nobody_home')));
    await c.disconnect();
    expect(c.values['demo_oil_c']!.number, greaterThan(0));
    expect(logSignals(sink)['demo_oil_c']!.source, '221101@7E0');
    // Every addressed read is followed by a return to the standard address.
    final tx = sink.of<QueryRecord>().map((q) => q.tx).toList();
    for (var i = 0; i < tx.length; i++) {
      if (tx[i] == 'ATSH7E0') {
        expect(tx.sublist(i, i + 3), ['ATSH7E0', '221101', 'ATSH7DF']);
      }
    }
    expect(tx, contains('ATSH7E0'));
  });

  test('scanning lists what the modules offer and reads each once', () async {
    c
      ..scanExtended = true
      ..extendedPids = [SimulatedCar.demoExtended];
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    // Live data does not wait for the scan.
    expect(sink.of<InfoRecord>().map((i) => i.key),
        isNot(contains('extended_dids_7E0')));
    await until(
        c,
        (_) => sink
            .of<EventRecord>()
            .any((e) => e.text == 'manufacturer data: scan finished'));
    await c.valueStream.where((v) => v.containsKey('rpm')).first;
    await c.disconnect();
    final log = SessionLog(sink.records);
    expect(log.info('extended_dids_7E0'), ['1101']);
    expect(log.info('extended_dids_7E1'), isEmpty);
    final tx = sink.of<QueryRecord>().map((q) => q.tx).toList();
    final logging = sink.records
        .indexWhere((r) => r is EventRecord && r.text == 'logging live data');
    final firstScan =
        sink.records.indexWhere((r) => r is QueryRecord && r.tx == '221000');
    expect(firstScan, greaterThan(logging));
    // A few requests at a time, each batch between the module's address
    // and the standard one, with live data in between.
    final start = tx.indexOf('221000');
    expect(tx.sublist(start - 1, start + 4),
        ['ATSH7E0', '221000', '221020', '221040', 'ATSH7DF']);
    expect(tx.sublist(start + 4, tx.indexOf('221060')),
        contains(startsWith('01')));
    // Every bitmap of the engine controller, then the one the
    // transmission controller answers with nothing in it.
    final bitmap = RegExp(r'^221[0-9A-F][02468ACE]0$');
    expect(tx.where(bitmap.hasMatch).toList(), [
      '221000', '221020', '221040', '221060', '221080', '2210A0', //
      '2210C0', '2210E0', '221100', '221000',
    ]);
    // What the bitmaps list is read straight after them.
    final listed = tx.sublist(tx.indexOf('221100') + 1);
    expect(listed.firstWhere((t) => t.startsWith('22')), '221101');
    for (var i = 0; i < tx.length; i++) {
      if (tx[i] == 'ATSH7E0' || tx[i] == 'ATSH7E1') {
        expect(tx.sublist(i + 1, i + 5), contains('ATSH7DF'));
      }
    }
    expect(sink.of<EventRecord>().map((e) => e.text),
        contains('manufacturer data: 7E0 offers 1 identifiers'));
  });

  test('GPS fixes are logged and show up as signals', () async {
    c.addGps(lat: 1, lon: 2); // no session: ignored
    await c.connect(SimulatedLink.adapter, sink: sink);
    await until(c, (s) => s.phase == Phase.logging);
    c.addGps(lat: 30.2672, lon: -97.7431, altM: 149, speedKmh: 52.5);
    expect(c.values['gps_speed_kmh']!.number, 52.5);
    await c.disconnect();
    final g = sink.of<GpsRecord>().single;
    expect(g.toJson(), containsPair('lat', 30.2672));
    final back = SessionLog.parse(SessionLog(sink.records).toText());
    expect(back.of<GpsRecord>().single.altM, 149);
    expect(SessionSummary(back).numeric['gps_speed_kmh']!.max, 52.5);
    expect(SessionSummary(back).gpsFixes, 1);
    expect(toCsv(back), contains('gps_lat'));
  });
}

Map<String, SignalInfo> logSignals(MemoryLogSink sink) =>
    SessionLog(sink.records).signals;
