import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2tech/app/format.dart';
import 'package:obd2tech/platform/log_transfer.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:obd2tech/services/car_profiles.dart';
import 'package:obd2tech/services/providers.dart';
import 'package:obd2tech/services/settings.dart';
import 'package:obd2tech/widgets/route_map.dart';
import 'package:obd2tech/widgets/signal_picker.dart';
import 'package:obd2tech/widgets/stacked_chart.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 400, height: 260, child: child)),
    ),
  );

  testWidgets('chart paints dense, sparse, flat and empty series', (
    tester,
  ) async {
    final dense = [for (var i = 0; i < 5000; i++) i / 50];
    await tester.pumpWidget(
      host(
        StackedChart.single(
          tMin: 0,
          tMax: 100,
          marks: const [(t: 40.0, text: 'Stumble'), (t: 999.0, text: 'later')],
          series: [
            ChartSeries(
              label: 'Engine speed',
              unit: 'rpm',
              t: dense,
              v: [for (final x in dense) 800 + 40 * (x % 7)],
            ),
            const ChartSeries(
              label: 'Coolant',
              unit: '°F',
              t: [0, 50, 100],
              v: [60, 60, 60],
            ),
            const ChartSeries(label: 'Nothing yet', unit: '', t: [], v: []),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // A cursor, then clearing it.
    await tester.tapAt(tester.getCenter(find.byType(StackedChart)));
    await tester.pump();
    await tester.drag(find.byType(StackedChart), const Offset(80, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a window with no samples in it does not throw', (tester) async {
    await tester.pumpWidget(
      host(
        StackedChart.single(
          tMin: 500,
          tMax: 500,
          series: [
            ChartSeries(label: 'rpm', unit: 'rpm', t: [1, 2], v: [1, 2]),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('two signals share a lane under a state band', (tester) async {
    await tester.pumpWidget(
      host(
        const StackedChart(
          tMin: 0,
          tMax: 100,
          bands: [
            ChartBand(
              label: 'Fuel system',
              t: [0, 20, 60],
              text: ['open loop', 'closed loop', ''],
            ),
          ],
          lanes: [
            [
              ChartSeries(
                label: 'Trim',
                unit: '%',
                t: [0, 50, 100],
                v: [1, -4, 2],
              ),
              ChartSeries(label: 'Purge', unit: '%', t: [0, 100], v: [0, 90]),
            ],
            [
              ChartSeries(label: 'Speed', unit: 'mph', t: [0, 100], v: [0, 60]),
            ],
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tapAt(tester.getCenter(find.byType(StackedChart)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(StackedChart.heightFor(2, bands: 1), StackedChart.heightFor(2) + 20);
    expect(laneKeys('stft_b1+evap_purge_pct'), ['stft_b1', 'evap_purge_pct']);
    expect(laneKeys('rpm'), ['rpm']);
  });

  testWidgets('pinching zooms in around the fingers, inside the limits', (
    tester,
  ) async {
    var range = (0.0, 100.0);
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, setState) => StackedChart(
            tMin: range.$1,
            tMax: range.$2,
            limitMax: 100,
            onZoom: (a, b) => setState(() => range = (a, b)),
            lanes: const [
              [
                ChartSeries(label: 'rpm', unit: '', t: [0, 100], v: [1, 2]),
              ],
            ],
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(StackedChart));
    final a = await tester.startGesture(
      center - const Offset(20, 0),
      pointer: 1,
    );
    final b = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 2,
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await a.moveBy(const Offset(-15, 0));
      await b.moveBy(const Offset(15, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pump();
    final span = range.$2 - range.$1;
    expect(span, lessThan(40));
    expect(span, greaterThan(5));
    // The middle of the chart stayed in the middle.
    expect((range.$1 + range.$2) / 2, closeTo(50, 4));

    // Pinching back out stops at the whole session.
    final c = await tester.startGesture(
      center - const Offset(150, 0),
      pointer: 3,
    );
    final d = await tester.startGesture(
      center + const Offset(150, 0),
      pointer: 4,
    );
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await c.moveBy(const Offset(14, 0));
      await d.moveBy(const Offset(-14, 0));
      await tester.pump();
    }
    await c.up();
    await d.up();
    await tester.pump();
    expect(range, (0.0, 100.0));
  });

  testWidgets('the picker pairs signals into one lane', (tester) async {
    List<String>? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await showSignalPicker(
                context,
                available: const ['rpm', 'stft', 'purge', 'speed'],
                selected: const ['rpm', 'stft+purge'],
                label: (k) => k.toUpperCase(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('With STFT'), findsOneWidget);
    // Speed joins rpm; purge stays with the short trim.
    await tester.tap(find.text('SPEED'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overlay-speed')));
    await tester.pumpAndSettle();
    // The trim already has company, so only rpm is on offer.
    expect(find.text('With STFT'), findsOneWidget);
    await tester.tap(find.text('With RPM').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picker-done')));
    await tester.pumpAndSettle();
    expect(picked, ['rpm+speed', 'stft+purge']);

    // Unchecking a signal drops its lane.
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RPM'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picker-done')));
    await tester.pumpAndSettle();
    expect(picked, ['stft+purge']);
  });

  testWidgets('route map paints a colored track', (tester) async {
    await tester.pumpWidget(
      host(
        RouteMap(
          legend: 'Speed mph',
          points: [
            for (var i = 0; i < 50; i++)
              (
                lat: 30.26 + i * 0.0004,
                lon: -97.74 + (i % 10) * 0.0003,
                value: i < 3 ? null : i.toDouble(),
              ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // Too little to draw, or nothing to color by: still no trouble.
    await tester.pumpWidget(host(const RouteMap(points: [])));
    await tester.pumpWidget(
      host(
        const RouteMap(
          points: [
            (lat: 1.0, lon: 1.0, value: null),
            (lat: 1.0, lon: 1.0, value: null),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(RouteMap.ramp(0), isNot(RouteMap.ramp(1)));
  });

  test('new logs are brought in from a folder, once', () async {
    final tmp = await Directory.systemTemp.createTemp('h18');
    addTearDown(() => tmp.delete(recursive: true));
    final from = await Directory('${tmp.path}/from').create();
    final into = await Directory('${tmp.path}/into').create();
    await File('${from.path}/obd_1.obd.jsonl').writeAsString('aaaa');
    await File('${from.path}/obd_2.obd.jsonl').writeAsString('bbbb');
    await File('${from.path}/notes.txt').writeAsString('not a log');
    // Already here and complete; and here but cut short.
    await File('${into.path}/obd_1.obd.jsonl').writeAsString('aaaa');
    await File('${into.path}/obd_2.obd.jsonl').writeAsString('bb');
    expect(await importLogs(from, into), 1);
    expect(await File('${into.path}/obd_2.obd.jsonl').readAsString(), 'bbbb');
    expect(File('${into.path}/notes.txt').existsSync(), isFalse);
    expect(await importLogs(from, into), 0);
    expect(await importLogs(into, into), 0);
    expect(
      () => importLogs(Directory('${tmp.path}/missing'), into),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('session series keeps numbers, states, the route and marks', () {
    final s = SessionSeries.of(
      SessionLog.parse('''
{"t":"q","ms":1000,"tx":"010C","rx":[],"dur":1,"d":{"rpm":900.0}}
{"t":"q","ms":1500,"tx":"0103","rx":[],"dur":1,"d":{"fuel_system_1":"closed loop","mil":true}}
{"t":"note","ms":1800,"text":"Noise"}
{"t":"q","ms":1700,"tx":"0103","rx":[],"dur":1,"d":{"fuel_system_1":"closed loop"}}
{"t":"gps","ms":1900,"lat":30.25,"lon":-97.75}
{"t":"q","ms":2200,"tx":"0103","rx":[],"dur":1,"d":{"fuel_system_1":"open loop"}}
{"t":"q","ms":2000,"tx":"010C","rx":[],"dur":1,"d":{"rpm":950.0}}
'''),
    );
    expect(s.series.keys, ['rpm']);
    expect(s.states['fuel_system_1']!.text, ['closed loop', 'open loop']);
    expect(s.states['fuel_system_1']!.t, [1.5, 2.2]);
    expect(bandKeys(s.states.keys), ['fuel_system_1']);
    expect(s.track.single, (t: 1.9, lat: 30.25, lon: -97.75));
    expect(s.series['rpm']!.t, [1.0, 2.0]);
    expect(s.series['rpm']!.v, [900.0, 950.0]);
    expect(s.marks.single, (t: 1.8, text: 'Noise'));
    expect(s.duration, 2.0);
  });

  test('history trims in chunks and keeps the newest', () {
    final h = SignalHistory();
    for (var i = 0; i < 4000; i++) {
      h.add(i.toDouble(), i.toDouble());
    }
    expect(h.t.length, lessThanOrEqualTo(3600));
    expect(h.v.last, 3999);
    expect(h.tail(3), [3997, 3998, 3999]);
  });

  test('the Forester definitions parse and scale as published', () {
    final defs = {
      for (final x in ExtendedPid.parseJson(
        File('assets/cars/subaru_forester_2014_fb25.json').readAsStringSync(),
      ))
        x.key: x,
    };
    expect(defs.length, 11);
    // The car answered 7E9046210D271 beside 61 °C coolant: 0x71 - 50.
    expect(defs['cvt_c']!.source, '2210D2@7E1');
    expect(defs['cvt_c']!.decode([0x71]), 63);
    // Never moved on the car, so no longer shipped.
    expect(defs.containsKey('alt_duty_pct'), isFalse);
    expect(defs['learned_timing_deg']!.source, '2210A5@7E0');
    expect(defs['learned_timing_deg']!.decode([124]), -2); // (A - 128) / 2
    expect(defs['target_rpm']!.decode([0x0A, 0x28]), 650); // word / 4
    expect(defs['pedal_pct']!.decode([255]), closeTo(100, 0.01));
    expect(defs['maf_v']!.decode([100]), 2); // A / 50
    expect(defs['oil_level_ok']!.decode([0xFF]), closeTo(1, 0.001));
    expect(defs['oil_level_ok']!.decode([0x00]), 0);
  });

  test('the Forester discovery set is the usual one plus raw readings', () {
    List<ExtendedPid> read(String name) =>
        ExtendedPid.parseJson(File('assets/cars/$name').readAsStringSync());
    final usual = read('subaru_forester_2014_fb25.json');
    final all = read('subaru_forester_2014_fb25_discovery.json');
    expect(all.length, 118);
    expect(all.map((x) => x.key).toSet().length, all.length);
    expect(all.map((x) => x.source).toSet().length, all.length);
    expect(
      all.take(usual.length).map((x) => '${x.key} ${x.source}'),
      usual.map((x) => '${x.key} ${x.source}'),
    );
    final raw = all.skip(usual.length).toList();
    for (final x in raw) {
      expect(x.key, matches(RegExp(r'^x7e[01]_[0-9a-f]{4}$')));
      expect(
        x.source,
        '22${x.key.substring(5).toUpperCase()}@'
        '${x.key.substring(1, 4).toUpperCase()}',
      );
      // Only ever a read of one identifier, which the policy lets through.
      final command = x.source.split('@').first;
      expect(checkCommand(command), command, reason: x.key);
    }
    final byKey = {for (final x in raw) x.key: x};
    // As the car answered: 7E904 62 104F 73 and 7E905 62 113A 0E54.
    expect(byKey['x7e1_104f']!.decode([0x73]), 0x73);
    expect(byKey['x7e1_113a']!.decode([0x0E, 0x54]), 0x0E54);
    // Named already, refused, or all ones on the car: not in the set.
    for (final gone in ['x7e1_10d2', 'x7e1_1041', 'x7e0_1089', 'x7e0_10b2']) {
      expect(byKey.containsKey(gone), isFalse, reason: gone);
    }
  });

  test('a known car gets its defaults once, by VIN', () async {
    final profiles = await CarProfile.parseIndex(
      File('assets/cars/profiles.json').readAsStringSync(),
      (f) async => File('assets/cars/$f').readAsStringSync(),
    );
    const vin = 'JF2SJAEC0EH000000'; // made up: 2014 Forester 2.5
    final p = profileFor(profiles, vin)!;
    expect(p.name, '2014 Subaru Forester 2.5');
    expect(profileFor(profiles, 'JF2SJAEC0FH000000'), isNull); // 2015
    expect(profileFor(profiles, 'JF2SJGEC0EH000000'), isNull); // 2.0 turbo
    expect(profileFor(profiles, SimulatedCar.vin), isNull);
    expect(profileFor(profiles, ''), isNull);

    // A fresh entry: definitions, grouping and a proper name.
    final fresh = p.applyTo(const Car(id: 'car-1', name: 'My car', vin: vin));
    expect(fresh.name, '2014 Subaru Forester 2.5');
    expect(fresh.groupRequests, isTrue);
    expect(fresh.profile, p.id);
    expect(ExtendedPid.parseJson(fresh.extendedJson).length, 11);

    // An older copy of the shipped set is brought up to date...
    final old = p.applyTo(
      const Car(
        id: 'car-1',
        name: 'Forester',
        vin: vin,
        extendedJson:
            '[{"key": "cvt_c", "did": "1017", "header": "7E1"},'
            ' {"key": "maf_v", "did": "10A1", "header": "7E0"}]',
      ),
    );
    expect(old.name, 'Forester');
    expect(old.extendedJson, p.definitions);

    // ...and so is a car that had an earlier revision of the profile,
    // without touching what the owner has set since.
    final earlier = p.applyTo(
      Car(
        id: 'car-1',
        name: 'Forester',
        vin: vin,
        profile: p.id,
        profileRevision: 1,
        groupRequests: false,
        extendedJson:
            '[{"key": "alt_duty_pct", "did": "10B2", "header": "7E0"}]',
      ),
    );
    expect(earlier.extendedJson, p.definitions);
    expect(earlier.profileRevision, p.revision);
    expect(earlier.groupRequests, isFalse);
    expect(earlier.name, 'Forester');
    // A car saved before revisions existed counts as revision 1.
    expect(
      Car.fromJson({'id': 'c', 'name': 'n', 'profile': p.id})!.profileRevision,
      1,
    );

    // ...the owner's own definitions are not touched...
    const mine = '[{"key": "my_value", "did": "1234"}]';
    final custom = p.applyTo(
      const Car(id: 'car-1', name: 'x', vin: vin, extendedJson: mine),
    );
    expect(custom.extendedJson, mine);
    expect(custom.groupRequests, isTrue);

    // ...and once applied, later changes stand.
    final changed = fresh.copyWith(extendedJson: '', groupRequests: false);
    expect(p.applyTo(changed), same(changed));
    expect(Car.fromJson(fresh.toJson())!.profile, p.id);
  });

  test('which car a log is from, read from its first lines', () {
    const head =
        '{"t":"header","format":1}\n'
        '{"t":"info","ms":5,"key":"supported_pids","value":["0C"]}\n'
        '{"t":"info","ms":9,"key":"vin","value":"JF2SJAEC0EH000000"}\n'
        '{"t":"info","ms":9,"key":"car","value":"Forester"}\n'
        '{"t":"q","ms":12,"tx":"010C","rx":["7E8'; // cut off mid-line
    expect(sessionCar(head), ('Forester', 'JF2SJAEC0EH000000'));
    expect(sessionCar('{"t":"header","format":1}\n'), (null, null));
    expect(sessionCar(''), (null, null));
  });

  test('unit conversion', () {
    expect(convertValue('speed_kmh', 100, us: true).unit, 'mph');
    expect(convertValue('speed_kmh', 100, us: true).value, closeTo(62.1, 0.1));
    expect(convertValue('coolant_c', 100, us: true).value, 212);
    expect(convertValue('coolant_c', 100, us: false).unit, '°C');
    expect(showValue('map_kpa', 101, us: true), (text: '14.6', unit: 'psi'));
    expect(showValue('mil', true, us: true).text, 'on');
  });
}
