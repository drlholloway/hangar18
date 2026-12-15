// The two lists that sort or filter what they show: sessions by car, and
// adapters with the Classic entry ahead of the same adapter's LE one.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:obd2tech/main.dart';
import 'package:obd2tech/services/car_profiles.dart';
import 'package:obd2tech/services/lifecycle_log.dart';
import 'package:obd2tech/services/providers.dart';
import 'package:obd2tech/services/settings.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A link that only finds adapters.
class _ListLink implements ObdLink {
  _ListLink(this.found);
  final List<AdapterInfo> found;

  @override
  Stream<AdapterInfo> discover({Duration? timeout}) =>
      Stream.fromIterable(found);
  @override
  Future<void> open(AdapterInfo adapter) async =>
      throw LinkException(LinkErrorKind.unavailable, 'a list only');
  @override
  Future<void> close() async {}
  @override
  bool get isOpen => false;
  @override
  AdapterInfo? get openAdapter => null;
  @override
  Stream<Uint8List> get input => const Stream.empty();
  @override
  Stream<String> get dropped => const Stream.empty();
  @override
  Future<void> write(Uint8List bytes) async {}
  @override
  Future<void> dispose() async {}
}

Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 300; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('timed out waiting for $finder');
}

Future<void> start(
  WidgetTester tester, {
  Map<String, Object> prefs = const {},
  Map<LinkKind, ObdLink> links = const {},
  List<SessionFile> sessions = const [],
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        linkProvider.overrideWith((ref) {
          final l = MultiLink(links);
          ref.onDispose(l.dispose);
          return l;
        }),
        carProfilesProvider.overrideWith((ref) async => <CarProfile>[]),
        logSinkFactoryProvider.overrideWithValue(
          () async => (MemoryLogSink(), null),
        ),
        sessionsProvider.overrideWith((ref) async => sessions),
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
}

SessionFile _log(String stamp, {String? car, String? vin}) => SessionFile(
  File('/tmp/obd2tech-test/obd_$stamp.obd.jsonl'),
  2048,
  DateTime(2026, 12, 1),
  car: car,
  vin: vin,
);

void main() {
  testWidgets('sessions can be narrowed to one car', (tester) async {
    await start(
      tester,
      prefs: {
        'activeCar': 'car-1',
        'garage': jsonEncode([
          const Car(id: 'car-1', name: 'Forester').toJson(),
          const Car(
            id: 'car-2',
            name: 'Truck',
            vin: '1FTFW1E50NF000000',
          ).toJson(),
        ]),
      },
      sessions: [
        _log('20261203_080000', car: 'Forester'),
        // From before logs carried the car's name: the VIN finds it.
        _log('20261202_090000', vin: '1FTFW1E50NF000000'),
        _log('20261201_100000', car: 'Forester'),
        // Nothing to go on: listed under "All cars" only.
        _log('20261130_110000'),
      ],
    );
    await tester.tap(find.text('Sessions').last);
    await pumpUntil(tester, find.text('All cars'));
    // The page ignores taps until its transition has finished.
    await tester.pumpAndSettle();

    Finder rows() => find.byIcon(Icons.description_outlined);
    // The chips scroll sideways; the test font makes them wide.
    Future<void> choose(String car) async {
      final chip = find.byKey(ValueKey('sessions-car-$car'));
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();
    }

    expect(rows(), findsNWidgets(4));
    expect(find.textContaining('Truck · '), findsOneWidget);
    expect(find.textContaining('Forester · '), findsNWidgets(2));
    expect(find.byKey(const ValueKey('sessions-car-Forester')), findsOneWidget);
    expect(find.byKey(const ValueKey('sessions-car-Truck')), findsOneWidget);

    await choose('Truck');
    expect(rows(), findsOneWidget);
    expect(find.textContaining('obd_20261202_090000'), findsOneWidget);

    await choose('Forester');
    expect(rows(), findsNWidgets(2));
    expect(find.textContaining('Truck · '), findsNothing);

    await choose('all');
    expect(rows(), findsNWidgets(4));
  });

  testWidgets('one car in the logs: no chips to choose from', (tester) async {
    await start(
      tester,
      sessions: [
        _log('20261203_080000', car: 'Forester'),
        _log('20261201_100000', car: 'Forester'),
      ],
    );
    await tester.tap(find.text('Sessions').last);
    await pumpUntil(tester, find.textContaining('Forester · '));
    expect(find.text('All cars'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('an adapter on both kinds of Bluetooth lists Classic first', (
    tester,
  ) async {
    await start(
      tester,
      links: {
        LinkKind.ble: _ListLink(const [
          AdapterInfo(
            id: 'le-1',
            name: 'VEEPEAK',
            kind: LinkKind.ble,
            rssi: -60,
            likelyObd: true,
          ),
          AdapterInfo(
            id: 'le-2',
            name: 'OBDII',
            kind: LinkKind.ble,
            likelyObd: true,
          ),
        ]),
        LinkKind.classic: _ListLink(const [
          AdapterInfo(
            id: 'bt-1',
            name: 'Veepeak',
            kind: LinkKind.classic,
            likelyObd: true,
          ),
        ]),
      },
    );
    await pumpUntil(tester, find.text('Veepeak'));
    await tester.pump(const Duration(milliseconds: 100));

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    // The adapter that is only on LE keeps its place; the one on both
    // has its LE entry moved below the Classic one, with the advice.
    expect(top('adapter-ble-le-2'), lessThan(top('adapter-classic-bt-1')));
    expect(top('adapter-classic-bt-1'), lessThan(top('adapter-ble-le-1')));
    final advice = find.textContaining('try the Classic entry first');
    expect(advice, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('adapter-ble-le-1')),
        matching: advice,
      ),
      findsOneWidget,
    );
  });

  test('lifecycle lines: a return that never reaches the front is said', () {
    const s = AppLifecycleState.values;
    List<String> run(List<AppLifecycleState> states) {
      final log = LifecycleLog();
      return [for (final x in states) ?log.next(x)];
    }

    const resumed = AppLifecycleState.resumed;
    const inactive = AppLifecycleState.inactive;
    const hidden = AppLifecycleState.hidden;
    const paused = AppLifecycleState.paused;
    expect(s, hasLength(5));

    // Away and back, the ordinary way.
    expect(
      run([resumed, inactive, hidden, paused, hidden, inactive, resumed]),
      ['app in front', 'app in the background', 'app in front'],
    );
    // The screen comes on under the lock screen and goes off again: the
    // app is shown without the focus, so it is never "resumed".
    expect(
      run([
        resumed,
        inactive,
        hidden,
        paused,
        hidden,
        inactive,
        hidden,
        paused,
      ]),
      [
        'app in front',
        'app in the background',
        'app shown, but not in front',
        'app in the background',
      ],
    );
    // A desktop window losing and regaining the focus says nothing new.
    expect(run([resumed, inactive, resumed, inactive, resumed]), [
      'app in front',
    ]);
    expect(run([resumed, AppLifecycleState.detached]), [
      'app in front',
      'app closing',
    ]);
  });
}
