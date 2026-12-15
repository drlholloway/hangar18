// Drives the whole app against the simulated car. With SCREENSHOTS=1 and
// --update-goldens (`just screenshots`) it also writes PNGs of each screen
// to docs/screenshots; those depend on this Mac's fonts, so they are not
// compared in a normal run.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:obd2tech/app/format.dart';
import 'package:obd2tech/features/settings/extended_screen.dart';
import 'package:obd2tech/main.dart';
import 'package:obd2tech/platform/gps.dart';
import 'package:obd2tech/services/car_profiles.dart';
import 'package:obd2tech/services/providers.dart';
import 'package:obd2tech/services/settings.dart';
import 'package:obd2tech/widgets/route_map.dart';
import 'package:obd2tech/widgets/stacked_chart.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGps implements GpsSource {
  @override
  Future<bool> allowed() async => true;
  @override
  Future<String?> request() async => null;
  @override
  Stream<GpsFix> fixes() => Stream.periodic(
    const Duration(seconds: 1),
    (_) => (
      lat: 30.2672,
      lon: -97.7431,
      altM: 149.0,
      speedKmh: 48.3,
      accuracyM: 4.0,
      heading: 90.0,
    ),
  );
}

final screenshots = Platform.environment.containsKey('SCREENSHOTS');

Future<void> loadFonts() async {
  final loader = FontLoader('Roboto');
  for (final f in [
    '/System/Library/Fonts/Supplemental/Arial.ttf',
    '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
    '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
  ]) {
    final file = File(f);
    if (file.existsSync()) {
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
  }
  await loader.load();
  final exe = Platform.resolvedExecutable;
  final at = exe.indexOf('/bin/cache/');
  if (at < 0) return;
  final icons = File(
    '${exe.substring(0, at)}'
    '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    final il = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await il.load();
  }
}

/// Pumps in 50 ms steps until [finder] matches, or fails after 15 s.
Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 300; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? '')
      .where((t) => t.isNotEmpty)
      .join(' | ');
  fail('timed out waiting for $finder. On screen: $texts');
}

void main() {
  if (screenshots) setUpAll(loadFonts);

  Future<void> shot(WidgetTester tester, String name) async {
    if (!screenshots) return;
    await tester.pump();
    await expectLater(
      find.byType(MaterialApp).first,
      matchesGoldenFile('../../../docs/screenshots/$name.png'),
    );
  }

  Future<MemoryLogSink> start(
    WidgetTester tester, {
    Size size = const Size(780, 1688),
    Map<String, Object> prefs = const {},
    List<CarProfile> profiles = const [],
  }) async {
    SharedPreferences.setMockInitialValues({'demoMode': true, ...prefs});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final sink = MemoryLogSink();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          linkProvider.overrideWith((ref) {
            final l = MultiLink({LinkKind.demo: SimulatedLink()});
            ref.onDispose(l.dispose);
            return l;
          }),
          gpsSourceProvider.overrideWithValue(_FakeGps()),
          // Loading the shipped profiles is real I/O, which the fake clock
          // never finishes; the profile tests read the files directly.
          carProfilesProvider.overrideWith((ref) async => profiles),
          logSinkFactoryProvider.overrideWithValue(() async => (sink, null)),
          sessionsProvider.overrideWith((ref) async => <SessionFile>[]),
          sessionsDirProvider.overrideWith(
            (ref) async => Directory('/tmp/obd2tech-test'),
          ),
          appInfoProvider.overrideWith(
            (ref) async => PackageInfo(
              appName: 'Hangar 18',
              packageName: 't',
              version: '0.1.0',
              buildNumber: '1',
            ),
          ),
        ],
        child: const Obd2TechApp(),
      ),
    );
    return sink;
  }

  testWidgets('connect to the demo car, watch, mark a moment, stop', (
    tester,
  ) async {
    // One value per request, which is what this walk-through looks at.
    final sink = await start(tester, prefs: {'groupRequests': false});

    // The adapter list scans on its own.
    await pumpUntil(tester, find.text('Demo car'));
    expect(find.text('Not connected'), findsOneWidget);
    await shot(tester, 'adapters');
    await tester.tap(find.text('Demo car'));

    await pumpUntil(tester, find.text('Recording'));
    expect(find.text(SimulatedCar.vin), findsOneWidget);
    expect(find.text('P0171'), findsOneWidget);
    expect(find.text('System too lean, bank 1'), findsOneWidget);
    expect(find.text('Check engine light is on'), findsOneWidget);
    expect(
      find.textContaining('Freeze frame stored for P0171'),
      findsOneWidget,
    );
    await shot(tester, 'vehicle');

    await tester.tap(find.text('Live').last);
    await pumpUntil(tester, find.text('Engine speed'));
    // US units by default: the car reports km/h and degrees Celsius.
    expect(find.text('mph'), findsOneWidget);
    expect(find.text('°F'), findsWidgets);
    await tester.pump(const Duration(seconds: 2));
    await shot(tester, 'live');

    // Tapping a gauge opens the chart with that signal added to the
    // defaults.
    await tester.tap(find.byKey(const ValueKey('tile-coolant_c')));
    await pumpUntil(tester, find.byKey(const ValueKey('live-chart')));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    );
    expect(container.read(settingsProvider).chartSignals, [
      'rpm',
      'speed_kmh',
      'throttle_pct',
      'stft_b1',
      'coolant_c',
    ]);
    // Choose signals: drop speed.
    await tester.tap(find.byKey(const ValueKey('chart-signals')));
    await pumpUntil(tester, find.byKey(const ValueKey('picker-done')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Speed'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('picker-done')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      container.read(settingsProvider).chartSignals,
      isNot(contains('speed_kmh')),
    );

    await tester.tap(find.byKey(const ValueKey('add-note')));
    await pumpUntil(tester, find.text('What happened?'));
    await tester.tap(find.text('Stumble'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sink.of<NoteRecord>().single.text, 'Stumble');
    // The mark is drawn on the chart.
    expect(container.read(liveDataProvider).marks.single.text, 'Stumble');
    await tester.pump(const Duration(seconds: 3));
    await shot(tester, 'chart');

    await tester.tap(find.text('Settings').last);
    await pumpUntil(tester, find.text('US units'));
    await shot(tester, 'settings');
    // Turn rpm off for recording, live.
    await tester.dragUntilVisible(
      find.text('Signals to record'),
      find.byType(ListView).last,
      const Offset(0, -150),
    );
    await tester.ensureVisible(find.text('Signals to record'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Signals to record'));
    await pumpUntil(tester, find.text('Fast signals only'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.scrollUntilVisible(
      find.widgetWithText(CheckboxListTile, 'Engine speed'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Engine speed'));
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(controllerProvider).excludedPids, {0x0C});
    expect(
      sink.of<EventRecord>().map((e) => e.text),
      contains('polling: skipping 0C'),
    );
    await tester.tap(find.byTooltip('Back to settings'));
    await pumpUntil(tester, find.text('Adapter console'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(find.text('Adapter console'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Adapter console'));
    await pumpUntil(tester, find.textContaining('010D'));

    await tester.tap(find.text('Vehicle').last);
    await pumpUntil(tester, find.byKey(const ValueKey('disconnect')));
    // Let the page transition finish so the tap lands.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byKey(const ValueKey('disconnect')));
    await pumpUntil(tester, find.text('Last session ended'));
    expect(find.text('disconnected by user'), findsOneWidget);
    expect(sink.closed, isTrue);
    expect(sink.records.first, isA<HeaderRecord>());
    expect(sink.records.last, isA<EndRecord>());
    expect(sink.of<QueryRecord>().length, greaterThan(100));

    // Let the snack bar and the screen-on plugin calls finish.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('GPS, manufacturer data, grouped requests and clearing codes', (
    tester,
  ) async {
    final sink = await start(
      tester,
      prefs: {
        'recordGps': true,
        'groupRequests': true,
        'extendedJson': extendedExample,
      },
    );
    await pumpUntil(tester, find.text('Demo car'));
    await tester.tap(find.text('Demo car'));
    await pumpUntil(tester, find.text('Recording'));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    );
    await tester.pump(const Duration(seconds: 3));
    final live = container.read(liveDataProvider);
    expect(live.values['gps_speed_kmh']!.number, 48.3);
    expect(live.values['demo_oil_c']!.number, greaterThan(0));
    expect(signalLabel('demo_oil_c'), 'Oil temperature (demo)');
    expect(sink.of<GpsRecord>().first.lat, 30.2672);
    expect(
      sink.of<QueryRecord>().where((q) => q.tx.length > 4 && q.tx[1] == '1'),
      isNotEmpty,
    );

    // Clearing codes needs the box ticked.
    await tester.ensureVisible(find.byKey(const ValueKey('clear-codes')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('clear-codes')));
    await pumpUntil(tester, find.text('Clear trouble codes?'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('The engine is running'), findsOneWidget);
    await shot(tester, 'clear_codes');
    await tester.tap(find.byKey(const ValueKey('clear-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sink.of<QueryRecord>().where((q) => q.tx == '04'), isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('clear-understood')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('clear-understood')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('clear-confirm')));
    await pumpUntil(tester, find.textContaining('Codes cleared'));
    expect(sink.of<QueryRecord>().where((q) => q.tx == '04').length, 1);
    expect(container.read(statusProvider).dtcs[DtcKind.stored], isEmpty);
    expect(find.text('P0171'), findsNothing);

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('disconnect')),
      find.byType(ListView).last,
      const Offset(0, 200),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('disconnect')));
    await pumpUntil(tester, find.text('Last session ended'));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('manufacturer data editor checks what is pasted', (tester) async {
    await start(tester);
    await pumpUntil(tester, find.text('Demo car'));
    await tester.tap(find.text('Settings').last);
    await pumpUntil(tester, find.text('Display'));
    await tester.dragUntilVisible(
      find.text('Manufacturer data'),
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Manufacturer data'));
    await pumpUntil(tester, find.byKey(const ValueKey('extended-save')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(
      find.byKey(const ValueKey('extended-json')),
      '[{"key": "rpm", "did": "1940"}]',
    );
    await tester.tap(find.byKey(const ValueKey('extended-save')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('already a standard signal'), findsOneWidget);
    // The buttons wrap onto a second row, which can sit under the
    // navigation bar until it is scrolled to.
    await tester.ensureVisible(find.byKey(const ValueKey('extended-example')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('extended-example')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('extended-save')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('extended-save')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('221101@7E0', skipOffstage: false),
      findsOneWidget,
    );
    // The definitions for the car this app was written for load and save.
    // Reading the asset is real I/O, which the fake clock does not run.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('extended-forester')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('"learned_timing_deg"'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('extended-save')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('extended-save')));
    await tester.pump(const Duration(milliseconds: 300));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    );
    expect(
      container.read(extendedPidsProvider).map((x) => x.key),
      containsAll(['maf_v', 'learned_timing_deg', 'oil_level_ok']),
    );
    await shot(tester, 'manufacturer_data');
  });

  testWidgets('garage: add a car, switch, edit and remove', (tester) async {
    await start(tester);
    await pumpUntil(tester, find.text('Demo car'));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    );
    await tester.tap(find.text('Settings').last);
    await pumpUntil(tester, find.text('Display'));
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('garage')),
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('garage')));
    await pumpUntil(tester, find.byKey(const ValueKey('garage-add')));
    expect(find.text('My car'), findsOneWidget);

    // A setting made now belongs to the first car.
    final notifier = container.read(settingsProvider.notifier);
    await notifier.set(
      container.read(settingsProvider).copyWith(groupRequests: false),
    );

    await tester.tap(find.byKey(const ValueKey('garage-add')));
    await pumpUntil(tester, find.byKey(const ValueKey('car-name')));
    await tester.enterText(find.byKey(const ValueKey('car-name')), 'Forester');
    await tester.enterText(find.byKey(const ValueKey('car-notes')), '2.5, CVT');
    await tester.tap(find.byKey(const ValueKey('car-save')));
    await pumpUntil(tester, find.text('Forester'));
    await tester.pump(const Duration(milliseconds: 500));
    var s = container.read(settingsProvider);
    expect(s.cars.map((c) => c.name), ['My car', 'Forester']);
    expect(s.car.name, 'Forester');
    expect(s.car.notes, '2.5, CVT');
    // The new car starts with its own settings.
    expect(s.groupRequests, isTrue);
    await shot(tester, 'garage');

    await tester.tap(find.text('My car'));
    await tester.pump(const Duration(milliseconds: 300));
    s = container.read(settingsProvider);
    expect(s.car.name, 'My car');
    expect(s.groupRequests, isFalse);

    await tester.tap(find.byKey(const ValueKey('car-edit-car-2')));
    await pumpUntil(tester, find.byKey(const ValueKey('car-delete')));
    await tester.tap(find.byKey(const ValueKey('car-delete')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(container.read(settingsProvider).cars.map((c) => c.name), [
      'My car',
    ]);
    // The last car cannot be removed.
    await tester.tap(find.byKey(const ValueKey('car-edit-car-1')));
    await pumpUntil(tester, find.byKey(const ValueKey('car-name')));
    expect(find.byKey(const ValueKey('car-delete')), findsNothing);
  });

  testWidgets('settings from before the garage become the first car', (
    tester,
  ) async {
    await start(
      tester,
      prefs: {
        'groupRequests': true,
        'extendedJson': extendedExample,
        'chartSignals': ['rpm'],
      },
    );
    await pumpUntil(tester, find.text('Demo car'));
    final s = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    ).read(settingsProvider);
    expect(s.cars.single.name, 'My car');
    expect(s.groupRequests, isTrue);
    expect(s.extendedJson, extendedExample);
    expect(s.chartSignals, ['rpm']);
  });

  testWidgets('connecting selects the saved car with that VIN', (tester) async {
    final sink = await start(
      tester,
      prefs: {
        'activeCar': 'car-1',
        'garage': jsonEncode([
          const Car(id: 'car-1', name: 'Other car').toJson(),
          const Car(
            id: 'car-2',
            name: 'Demo',
            vin: SimulatedCar.vin,
            extendedJson: extendedExample,
          ).toJson(),
        ]),
      },
    );
    await pumpUntil(tester, find.text('Demo car'));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    );
    expect(container.read(settingsProvider).car.name, 'Other car');
    await tester.tap(find.text('Demo car'));
    await pumpUntil(tester, find.text('Recording'));
    expect(container.read(settingsProvider).car.name, 'Demo');
    expect(find.text('Demo'), findsWidgets);
    expect(find.byKey(const ValueKey('open-garage')), findsNothing);
    // Its manufacturer data was in place for this very session.
    final log = SessionLog(sink.records);
    expect(log.info('car'), 'Demo');
    expect(log.signals.keys, contains('demo_oil_c'));

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('disconnect')),
      find.byType(ListView).last,
      const Offset(0, 200),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('disconnect')));
    await pumpUntil(tester, find.text('Last session ended'));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('chart extras and the route map render', (tester) async {
    tester.view.physicalSize = const Size(780, 1500);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final t = [for (var i = 0; i <= 600; i++) i.toDouble()];
    double wave(double x, double period) => math.sin(x / period * 2 * math.pi);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                SizedBox(
                  height: StackedChart.heightFor(2, bands: 1),
                  child: StackedChart(
                    tMin: 0,
                    tMax: 600,
                    marks: const [(t: 410.0, text: 'Stumble')],
                    bands: const [
                      ChartBand(
                        label: 'Fuel system',
                        t: [0, 80, 300, 330],
                        text: [
                          'open loop (not warm)',
                          'closed loop',
                          'open loop (load or decel)',
                          'closed loop',
                        ],
                      ),
                    ],
                    lanes: [
                      [
                        ChartSeries(
                          label: 'Short term fuel trim',
                          unit: '%',
                          t: t,
                          v: [for (final x in t) 4 * wave(x, 90) - 2],
                        ),
                        ChartSeries(
                          label: 'Purge',
                          unit: '%',
                          decimals: 0,
                          t: t,
                          v: [for (final x in t) x > 200 && x < 420 ? 80 : 0],
                        ),
                      ],
                      [
                        ChartSeries(
                          label: 'Vehicle speed',
                          unit: 'mph',
                          decimals: 0,
                          t: t,
                          v: [for (final x in t) 30 + 25 * wave(x, 400)],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 320,
                  child: RouteMap(
                    legend: 'Vehicle speed mph',
                    format: (v) => v.toStringAsFixed(0),
                    points: [
                      for (final x in t)
                        (
                          lat: 30.27 + 0.02 * wave(x, 600) + x * 0.00002,
                          lon: -97.74 + 0.03 * wave(x + 150, 600),
                          value: 30 + 25 * wave(x, 400),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await shot(tester, 'chart_extras');
  });

  testWidgets('a car the app knows gets its defaults on first connecting', (
    tester,
  ) async {
    final sink = await start(
      tester,
      profiles: [
        CarProfile(
          id: 'demo',
          name: 'Simulated hatchback',
          vinPrefix: SimulatedCar.vin.substring(0, 6),
          definitions: extendedExample,
          groupRequests: true,
        ),
      ],
      prefs: {
        'garage': jsonEncode([
          const Car(
            id: 'car-1',
            name: 'My car',
            vin: SimulatedCar.vin,
          ).toJson(),
        ]),
      },
    );
    await pumpUntil(tester, find.text('Demo car'));
    await tester.tap(find.text('Demo car'));
    await pumpUntil(tester, find.text('Recording'));
    final car = ProviderScope.containerOf(
      tester.element(find.byType(Obd2TechApp)),
    ).read(settingsProvider).car;
    expect(car.name, 'Simulated hatchback');
    expect(car.profile, 'demo');
    expect(car.groupRequests, isTrue);
    expect(car.extendedJson, extendedExample);
    // In place for this very session.
    final log = SessionLog(sink.records);
    expect(log.info('car'), 'Simulated hatchback');
    expect(log.signals.keys, contains('demo_oil_c'));

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('disconnect')),
      find.byType(ListView).last,
      const Offset(0, 200),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('disconnect')));
    await pumpUntil(tester, find.text('Last session ended'));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('wide layout uses a navigation rail', (tester) async {
    await start(tester, size: const Size(2400, 1600));
    await pumpUntil(tester, find.text('Demo car'));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.text('Sessions'));
    await pumpUntil(tester, find.textContaining('No sessions yet'));
    await tester.tap(find.text('Live'));
    await pumpUntil(tester, find.text('Choose an adapter'));
  });
}
