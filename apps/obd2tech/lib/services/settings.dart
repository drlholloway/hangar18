import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One saved car and everything that is set up per car: what to record,
/// how to ask for it, the manufacturer definitions and the chart.
class Car {
  const Car({
    required this.id,
    required this.name,
    this.vin = '',
    this.notes = '',
    this.profile = '',
    this.profileRevision = 0,
    this.chartSignals = const [],
    this.excludedPids = const {},
    this.fastOnly = false,
    this.groupRequests = true,
    this.extendedJson = '',
    this.scanExtended = false,
  });

  /// Stable for the life of the entry; never shown.
  final String id;
  final String name;

  /// Filled in from the car the first time it is connected, and used to
  /// pick the right entry afterwards. Empty until then.
  final String vin;

  /// The id of the built-in profile whose defaults this car was given, so
  /// they are applied once and the owner's later changes stand. Empty for
  /// none.
  final String profile;

  /// Which revision of that profile's definitions the car has.
  final int profileRevision;

  /// Whatever the owner wants to remember: engine, mileage, what is wrong.
  final String notes;

  /// Chart lanes, in order: a signal key, or two joined with `+` to share
  /// a lane. Empty means "pick for me".
  final List<String> chartSignals;

  /// PIDs not polled while recording.
  final Set<int> excludedPids;

  /// Poll only the fast signals.
  final bool fastOnly;

  /// Ask for several fast PIDs in one request.
  final bool groupRequests;

  /// Manufacturer-specific definitions, as the JSON the user saved.
  final String extendedJson;

  /// List and read every manufacturer identifier at session start.
  final bool scanExtended;

  Car copyWith({
    String? name,
    String? vin,
    String? notes,
    String? profile,
    int? profileRevision,
    List<String>? chartSignals,
    Set<int>? excludedPids,
    bool? fastOnly,
    bool? groupRequests,
    String? extendedJson,
    bool? scanExtended,
  }) => Car(
    id: id,
    profile: profile ?? this.profile,
    profileRevision: profileRevision ?? this.profileRevision,
    name: name ?? this.name,
    vin: vin ?? this.vin,
    notes: notes ?? this.notes,
    chartSignals: chartSignals ?? this.chartSignals,
    excludedPids: excludedPids ?? this.excludedPids,
    fastOnly: fastOnly ?? this.fastOnly,
    groupRequests: groupRequests ?? this.groupRequests,
    extendedJson: extendedJson ?? this.extendedJson,
    scanExtended: scanExtended ?? this.scanExtended,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'vin': vin,
    'notes': notes,
    'profile': profile,
    'profileRevision': profileRevision,
    'chartSignals': chartSignals,
    'excludedPids': [for (final x in excludedPids) x.toRadixString(16)],
    'fastOnly': fastOnly,
    'groupRequests': groupRequests,
    'extendedJson': extendedJson,
    'scanExtended': scanExtended,
  };

  static Car? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    List<String> strings(Object? v) => [
      if (v is List)
        for (final x in v)
          if (x is String) x,
    ];
    return Car(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : 'Car',
      vin: j['vin'] is String ? j['vin'] as String : '',
      notes: j['notes'] is String ? j['notes'] as String : '',
      profile: j['profile'] is String ? j['profile'] as String : '',
      profileRevision: j['profileRevision'] is int
          ? j['profileRevision'] as int
          : (j['profile'] is String && j['profile'] != '' ? 1 : 0),
      chartSignals: strings(j['chartSignals']),
      excludedPids: {
        for (final h in strings(j['excludedPids'])) ?int.tryParse(h, radix: 16),
      },
      fastOnly: j['fastOnly'] == true,
      groupRequests: j['groupRequests'] != false,
      extendedJson: j['extendedJson'] is String
          ? j['extendedJson'] as String
          : '',
      scanExtended: j['scanExtended'] == true,
    );
  }
}

const _firstCar = Car(id: 'car-1', name: 'My car');

class Settings {
  const Settings({
    this.themeMode = 'system',
    this.usUnits = true,
    this.demoMode = false,
    this.keepAwake = false,
    this.serialBaud = 38400,
    this.chartWindow = 120,
    this.recordGps = false,
    this.copyToDocuments = false,
    this.importFolder = '',
    this.cars = const [_firstCar],
    this.activeCarId = 'car-1',
  });

  final String themeMode; // system | light | dark

  /// Show mph, degrees Fahrenheit and psi. Logs are always metric, as the
  /// standard defines the values.
  final bool usUnits;

  /// Offer the simulated car in the adapter list.
  final bool demoMode;

  /// Keep the screen on while connected, so Android does not suspend the
  /// app in the middle of a drive.
  final bool keepAwake;

  /// Line speed for USB serial adapters.
  final int serialBaud;

  /// Seconds of history the live chart shows.
  final int chartWindow;

  /// Record the device's GPS position alongside the car's data.
  final bool recordGps;

  /// Android: also put each finished log in the shared Documents/Hangar18
  /// folder, where a file manager, a sync app or a USB cable can reach it.
  final bool copyToDocuments;

  /// Desktop: a folder to bring new logs in from (the place a sync app
  /// drops the phone's Documents/Hangar18, say). Empty for none.
  final String importFolder;

  /// The garage. Never empty.
  final List<Car> cars;
  final String activeCarId;

  /// The car being worked on.
  Car get car =>
      cars.firstWhere((c) => c.id == activeCarId, orElse: () => cars.first);

  // The active car's settings, where the rest of the app reads them.
  List<String> get chartSignals => car.chartSignals;
  Set<int> get excludedPids => car.excludedPids;
  bool get fastOnly => car.fastOnly;
  bool get groupRequests => car.groupRequests;
  String get extendedJson => car.extendedJson;
  bool get scanExtended => car.scanExtended;

  /// The saved car with this VIN, if any.
  Car? carWithVin(String vin) {
    if (vin.isEmpty) return null;
    for (final c in cars) {
      if (c.vin == vin) return c;
    }
    return null;
  }

  /// A copy with [car] replacing the entry that has its id.
  Settings withCar(Car car) => copyWith(
    cars: [
      for (final c in cars)
        if (c.id == car.id) car else c,
    ],
  );

  /// The per-car arguments change the active car.
  Settings copyWith({
    String? themeMode,
    bool? usUnits,
    bool? demoMode,
    bool? keepAwake,
    int? serialBaud,
    int? chartWindow,
    bool? recordGps,
    bool? copyToDocuments,
    String? importFolder,
    List<Car>? cars,
    String? activeCarId,
    List<String>? chartSignals,
    Set<int>? excludedPids,
    bool? fastOnly,
    bool? groupRequests,
    String? extendedJson,
    bool? scanExtended,
  }) {
    final perCar =
        chartSignals != null ||
        excludedPids != null ||
        fastOnly != null ||
        groupRequests != null ||
        extendedJson != null ||
        scanExtended != null;
    final active = activeCarId ?? this.activeCarId;
    var list = cars ?? this.cars;
    if (perCar) {
      list = [
        for (final c in list)
          if (c.id == active)
            c.copyWith(
              chartSignals: chartSignals,
              excludedPids: excludedPids,
              fastOnly: fastOnly,
              groupRequests: groupRequests,
              extendedJson: extendedJson,
              scanExtended: scanExtended,
            )
          else
            c,
      ];
    }
    return Settings(
      themeMode: themeMode ?? this.themeMode,
      usUnits: usUnits ?? this.usUnits,
      demoMode: demoMode ?? this.demoMode,
      keepAwake: keepAwake ?? this.keepAwake,
      serialBaud: serialBaud ?? this.serialBaud,
      chartWindow: chartWindow ?? this.chartWindow,
      recordGps: recordGps ?? this.recordGps,
      copyToDocuments: copyToDocuments ?? this.copyToDocuments,
      importFolder: importFolder ?? this.importFolder,
      cars: list,
      activeCarId: active,
    );
  }
}

class SettingsNotifier extends Notifier<Settings> {
  SharedPreferences? _prefs;

  @override
  Settings build() {
    _load();
    return const Settings();
  }

  Future<void> _load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    if (!ref.mounted) return;
    var cars = <Car>[];
    final saved = p.getString('garage');
    if (saved != null) {
      try {
        final list = jsonDecode(saved);
        if (list is List) {
          cars = [for (final j in list) ?Car.fromJson(j)];
        }
      } on FormatException {
        // Falls through to the settings from before there was a garage.
      }
    }
    if (cars.isEmpty) {
      // Before the garage, these were the app's only settings: they become
      // the first car.
      cars = [
        _firstCar.copyWith(
          chartSignals: p.getStringList('chartSignals') ?? const [],
          excludedPids: {
            for (final h in p.getStringList('excludedPids') ?? const <String>[])
              ?int.tryParse(h, radix: 16),
          },
          fastOnly: p.getBool('fastOnly') ?? false,
          groupRequests: p.getBool('groupRequests') ?? true,
          extendedJson: p.getString('extendedJson') ?? '',
          scanExtended: p.getBool('scanExtended') ?? false,
        ),
      ];
    }
    final active = p.getString('activeCar');
    state = Settings(
      themeMode: p.getString('themeMode') ?? 'system',
      usUnits: p.getBool('usUnits') ?? true,
      demoMode: p.getBool('demoMode') ?? false,
      keepAwake: p.getBool('keepAwake') ?? false,
      serialBaud: p.getInt('serialBaud') ?? 38400,
      chartWindow: p.getInt('chartWindow') ?? 120,
      recordGps: p.getBool('recordGps') ?? false,
      copyToDocuments: p.getBool('copyToDocuments') ?? false,
      importFolder: p.getString('importFolder') ?? '',
      cars: cars,
      activeCarId: cars.any((c) => c.id == active) ? active! : cars.first.id,
    );
  }

  Future<void> set(Settings s) async {
    state = s;
    final p = _prefs ?? await SharedPreferences.getInstance();
    await p.setString('themeMode', s.themeMode);
    await p.setBool('usUnits', s.usUnits);
    await p.setBool('demoMode', s.demoMode);
    await p.setBool('keepAwake', s.keepAwake);
    await p.setInt('serialBaud', s.serialBaud);
    await p.setInt('chartWindow', s.chartWindow);
    await p.setBool('recordGps', s.recordGps);
    await p.setBool('copyToDocuments', s.copyToDocuments);
    await p.setString('importFolder', s.importFolder);
    await p.setString(
      'garage',
      jsonEncode([for (final c in s.cars) c.toJson()]),
    );
    await p.setString('activeCar', s.activeCarId);
  }

  // ------------------------------------------------------------ garage

  /// Adds a car and makes it the active one. Returns it.
  Future<Car> addCar({required String name, String vin = ''}) async {
    var n = state.cars.length + 1;
    while (state.cars.any((c) => c.id == 'car-$n')) {
      n++;
    }
    final car = Car(id: 'car-$n', name: name, vin: vin);
    await set(state.copyWith(cars: [...state.cars, car], activeCarId: car.id));
    return car;
  }

  Future<void> selectCar(String id) async {
    if (state.cars.any((c) => c.id == id)) {
      await set(state.copyWith(activeCarId: id));
    }
  }

  Future<void> updateCar(Car car) => set(state.withCar(car));

  /// Removes a car; the garage keeps at least one.
  Future<void> removeCar(String id) async {
    if (state.cars.length < 2) return;
    final left = [
      for (final c in state.cars)
        if (c.id != id) c,
    ];
    await set(
      state.copyWith(
        cars: left,
        activeCarId: state.activeCarId == id
            ? left.first.id
            : state.activeCarId,
      ),
    );
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, Settings>(
  SettingsNotifier.new,
);
