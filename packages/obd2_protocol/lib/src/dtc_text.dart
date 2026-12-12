/// Plain-language descriptions of the generic (SAE J2012) trouble codes,
/// written for this app. Manufacturer-specific codes (P1xxx, most of
/// P3xxx, and the chassis and body ranges) mean different things on
/// different makes, so they get only their family unless the VIN names a
/// maker whose own list the app has.
library;

import 'dtc_text_makers.dart';
import 'dtc_text_subaru.dart';

/// What [code] means: the specific description when the code is a generic
/// one this table knows, or one of the maker's own when [vin] says whose
/// car it is and the app has that maker's list; otherwise its family,
/// otherwise null.
String? describeDtc(String code, {String? vin}) =>
    dtcDescription(code) ?? makerDtcDescription(code, vin) ?? dtcFamily(code);

/// The maker's own meaning of [code] on the car with [vin], marked with
/// the maker's name, or null. The maker is the VIN's first three
/// characters (the world manufacturer identifier).
String? makerDtcDescription(String code, String? vin) {
  if (vin == null || vin.length < 3) return null;
  final wmi = vin.substring(0, 3).toUpperCase();
  for (final m in _makers) {
    if (!m.wmis.contains(wmi)) continue;
    final text = m.codes[code.toUpperCase()];
    return text == null ? null : '$text (${m.name})';
  }
  return null;
}

/// Makers whose own codes the app knows, by the identifiers of their car
/// and light truck plants (North American and home-market ones).
const _makers = <({String name, Set<String> wmis, Map<String, String> codes})>[
  (
    name: 'Subaru',
    wmis: {'JF1', 'JF2', 'JF3', '4S3', '4S4'},
    codes: subaruDtcs,
  ),
  (
    name: 'Ford',
    wmis: {
      '1FA', '1FB', '1FC', '1FD', '1FM', '1FT', '2FA', '2FM', '2FT', //
      '3FA', '3FM', '3FT', '1ZV', 'NM0', '1LN', '2LM', '3LN', '5LM', //
      '1ME', '2ME', '4M2',
    },
    codes: fordDtcs,
  ),
  (
    name: 'GM',
    wmis: {
      '1G1', '1G2', '1G3', '1G4', '1G6', '1G8', '1GB', '1GC', '1GK', //
      '1GM', '1GN', '1GT', '1GY', '2G1', '2G2', '2G4', '2GC', '2GK', //
      '2GN', '2GT', '3G1', '3G5', '3G7', '3GC', '3GK', '3GN', '3GT', //
      '5GA', '5GT', '5GZ', 'KL7', 'KL8',
    },
    codes: gmDtcs,
  ),
  (
    name: 'Toyota',
    wmis: {
      'JT2', 'JT3', 'JT4', 'JT6', 'JT8', 'JTD', 'JTE', 'JTH', 'JTJ', //
      'JTK', 'JTL', 'JTM', 'JTN', '2T1', '2T2', '2T3', '3TM', '4T1', //
      '4T3', '4T4', '5TB', '5TD', '5TE', '5TF', '5TN', '5YF', '58A',
    },
    codes: toyotaDtcs,
  ),
  (
    name: 'Honda',
    wmis: {
      'JHM', 'JHL', 'JH4', '1HG', '2HG', '3HG', '19X', '19U', '5FN', //
      '5FP', '5J6', '5J8', '2HK', '2HN', '2HJ', 'SHH', '5KB', '7FA', //
      '3CZ', '5FR',
    },
    codes: hondaDtcs,
  ),
];

/// The specific description of a generic code, or null.
String? dtcDescription(String code) => _table[code.toUpperCase()];

/// How many codes have a specific description.
int get dtcDescriptionCount => _table.length;

/// The broad area a code belongs to, or null if it is not a code.
String? dtcFamily(String code) {
  final c = code.toUpperCase();
  if (!RegExp(r'^[PCBU][0-3][0-9A-F]{3}$').hasMatch(c)) return null;
  final generic = c[1] == '0' || (c[0] == 'P' && c[1] == '2');
  if (c[0] != 'P') {
    final area = switch (c[0]) {
      'C' => 'Chassis',
      'B' => 'Body',
      _ => 'Network communication',
    };
    return generic ? area : '$area, manufacturer specific';
  }
  if (c[1] == '1') return 'Powertrain, manufacturer specific';
  if (c[1] == '3' && c.compareTo('P3400') < 0) {
    return 'Powertrain, manufacturer specific';
  }
  if (c.startsWith('P0A') || c.startsWith('P0B') || c.startsWith('P0C')) {
    return 'Hybrid or electric propulsion';
  }
  return switch (c[2]) {
    '0' || '1' || '2' => 'Fuel and air metering',
    '3' => 'Ignition system or misfire',
    '4' => 'Auxiliary emission controls',
    '5' => 'Vehicle speed, idle control and auxiliary inputs',
    '6' => 'Computer and output circuits',
    '7' || '8' || '9' => 'Transmission',
    _ => 'Powertrain',
  };
}

final Map<String, String> _table = _build();

String _hex(int n) => n.toRadixString(16).toUpperCase().padLeft(4, '0');

Map<String, String> _build() {
  final t = <String, String>{};
  void put(int n, String text, [String letter = 'P']) =>
      t['$letter${_hex(n)}'] = text;

  /// Consecutive codes sharing a subject: `run(0x100, 'X', [...])` gives
  /// "X circuit", "X circuit range or performance" and so on.
  void run(int first, String subject, List<String> suffixes) {
    for (final (i, s) in suffixes.indexed) {
      if (s.isNotEmpty) put(first + i, '$subject $s');
    }
  }

  const circuit5 = [
    'circuit',
    'circuit range or performance',
    'circuit low',
    'circuit high',
    'circuit intermittent',
  ];
  const control3 = [
    'control circuit',
    'control circuit low',
    'control circuit high'
  ];
  const solenoid5 = [
    'malfunction',
    'performance or stuck off',
    'stuck on',
    'electrical',
    'intermittent',
  ];

  // ---- P00xx: fuel and air metering, auxiliary emission controls
  run(0x0001, 'Fuel volume regulator', [
    'control circuit open',
    'control circuit range or performance',
    'control circuit low',
    'control circuit high',
  ]);
  run(0x0005, 'Fuel shutoff valve A', control3);
  put(0x0008, 'Engine position system performance, bank 1');
  put(0x0009, 'Engine position system performance, bank 2');
  for (final (base, cam, bank) in const [
    (0x0010, 'Intake', 1),
    (0x0013, 'Exhaust', 1),
    (0x0020, 'Intake', 2),
    (0x0023, 'Exhaust', 2),
  ]) {
    put(base, '$cam camshaft position actuator circuit, bank $bank');
    put(base + 1,
        '$cam camshaft timing over-advanced or system performance, bank $bank');
    put(base + 2, '$cam camshaft timing over-retarded, bank $bank');
  }
  put(0x0016, 'Crankshaft and intake camshaft position correlation, bank 1');
  put(0x0017, 'Crankshaft and exhaust camshaft position correlation, bank 1');
  put(0x0018, 'Crankshaft and intake camshaft position correlation, bank 2');
  put(0x0019, 'Crankshaft and exhaust camshaft position correlation, bank 2');
  put(0x0026, 'Intake valve control solenoid range or performance, bank 1');
  put(0x0027, 'Exhaust valve control solenoid range or performance, bank 1');
  put(0x0028, 'Intake valve control solenoid range or performance, bank 2');
  put(0x0029, 'Exhaust valve control solenoid range or performance, bank 2');
  for (final (base, where) in const [
    (0x0030, 'bank 1 sensor 1'),
    (0x0036, 'bank 1 sensor 2'),
    (0x0042, 'bank 1 sensor 3'),
    (0x0050, 'bank 2 sensor 1'),
    (0x0056, 'bank 2 sensor 2'),
    (0x0062, 'bank 2 sensor 3'),
  ]) {
    put(base, 'Oxygen sensor heater control circuit, $where');
    put(base + 1, 'Oxygen sensor heater control circuit low, $where');
    put(base + 2, 'Oxygen sensor heater control circuit high, $where');
  }
  run(0x0033, 'Turbocharger or supercharger bypass valve', control3);
  put(0x0040,
      'Oxygen sensor signals swapped, bank 1 sensor 1 and bank 2 sensor 1');
  put(0x0041,
      'Oxygen sensor signals swapped, bank 1 sensor 2 and bank 2 sensor 2');
  put(0x0053, 'Oxygen sensor heater resistance, bank 1 sensor 1');
  put(0x0054, 'Oxygen sensor heater resistance, bank 1 sensor 2');
  put(0x0055, 'Oxygen sensor heater resistance, bank 1 sensor 3');
  put(0x0059, 'Oxygen sensor heater resistance, bank 2 sensor 1');
  put(0x0060, 'Oxygen sensor heater resistance, bank 2 sensor 2');
  put(0x0061, 'Oxygen sensor heater resistance, bank 2 sensor 3');
  put(0x0068, 'Manifold pressure or air flow does not match throttle position');
  put(0x0069, 'Manifold pressure does not match barometric pressure');
  run(0x0070, 'Ambient air temperature sensor', circuit5);
  run(0x0075, 'Intake valve control solenoid, bank 1,',
      ['circuit', 'circuit low', 'circuit high']);
  run(0x0078, 'Exhaust valve control solenoid, bank 1,',
      ['circuit', 'circuit low', 'circuit high']);
  run(0x0081, 'Intake valve control solenoid, bank 2,',
      ['circuit', 'circuit low', 'circuit high']);
  run(0x0084, 'Exhaust valve control solenoid, bank 2,',
      ['circuit', 'circuit low', 'circuit high']);
  put(0x0087, 'Fuel rail or system pressure too low');
  put(0x0088, 'Fuel rail or system pressure too high');
  put(0x0089, 'Fuel pressure regulator performance');
  run(0x0090, 'Fuel pressure regulator', control3);
  put(0x0093, 'Fuel system leak detected, large leak');
  put(0x0094, 'Fuel system leak detected, small leak');
  run(0x0095, 'Intake air temperature sensor 2', circuit5);

  // ---- P01xx: fuel and air metering
  run(0x0100, 'Mass air flow sensor', circuit5);
  run(0x0105, 'Manifold absolute pressure or barometric pressure sensor',
      circuit5);
  run(0x0110, 'Intake air temperature sensor', circuit5);
  run(0x0115, 'Engine coolant temperature sensor', circuit5);
  run(0x0120, 'Throttle or pedal position sensor A', circuit5);
  put(0x0125, 'Coolant temperature too low for closed-loop fuel control');
  put(0x0126, 'Coolant temperature too low for stable operation');
  put(0x0127, 'Intake air temperature too high');
  put(0x0128, 'Coolant thermostat: coolant stays below regulating temperature');
  put(0x0129, 'Barometric pressure too low');
  for (final (base, where) in const [
    (0x0130, 'bank 1 sensor 1'),
    (0x0136, 'bank 1 sensor 2'),
    (0x0142, 'bank 1 sensor 3'),
    (0x0150, 'bank 2 sensor 1'),
    (0x0156, 'bank 2 sensor 2'),
    (0x0162, 'bank 2 sensor 3'),
  ]) {
    put(base, 'Oxygen sensor circuit, $where');
    put(base + 1, 'Oxygen sensor circuit low voltage, $where');
    put(base + 2, 'Oxygen sensor circuit high voltage, $where');
    put(base + 3, 'Oxygen sensor slow response, $where');
    put(base + 4, 'Oxygen sensor no activity detected, $where');
    put(base + 5, 'Oxygen sensor heater circuit, $where');
  }
  put(0x0148, 'Fuel delivery error');
  put(0x0149, 'Fuel timing error');
  put(0x0168, 'Fuel temperature too high');
  put(0x0169, 'Incorrect fuel composition');
  put(0x0170, 'Fuel trim, bank 1');
  put(0x0171, 'System too lean, bank 1');
  put(0x0172, 'System too rich, bank 1');
  put(0x0173, 'Fuel trim, bank 2');
  put(0x0174, 'System too lean, bank 2');
  put(0x0175, 'System too rich, bank 2');
  run(0x0176, 'Fuel composition sensor', circuit5.sublist(0, 4));
  run(0x0180, 'Fuel temperature sensor A', circuit5);
  run(0x0185, 'Fuel temperature sensor B', circuit5);
  run(0x0190, 'Fuel rail pressure sensor', circuit5);
  run(0x0195, 'Engine oil temperature sensor', circuit5);

  // ---- P02xx: injectors, throttle, fuel pump, boost
  put(0x0200, 'Injector circuit');
  for (var c = 1; c <= 12; c++) {
    put(0x0200 + c, 'Injector circuit, cylinder $c');
  }
  put(0x0213, 'Cold start injector 1');
  put(0x0214, 'Cold start injector 2');
  put(0x0215, 'Engine shutoff solenoid');
  put(0x0216, 'Injection timing control circuit');
  put(0x0217, 'Engine coolant over temperature');
  put(0x0218, 'Transmission fluid over temperature');
  put(0x0219, 'Engine overspeed');
  run(0x0220, 'Throttle or pedal position sensor B', circuit5);
  run(0x0225, 'Throttle or pedal position sensor C', circuit5);
  put(0x0230, 'Fuel pump primary circuit');
  put(0x0231, 'Fuel pump secondary circuit low');
  put(0x0232, 'Fuel pump secondary circuit high');
  put(0x0233, 'Fuel pump secondary circuit intermittent');
  put(0x0234, 'Turbocharger or supercharger overboost');
  run(0x0235, 'Boost pressure sensor A', circuit5.sublist(0, 4));
  run(0x0243, 'Turbocharger wastegate solenoid A',
      ['circuit', 'range or performance', 'circuit low', 'circuit high']);
  for (var c = 1; c <= 8; c++) {
    final base = 0x0261 + (c - 1) * 3;
    put(base, 'Injector circuit low, cylinder $c');
    put(base + 1, 'Injector circuit high, cylinder $c');
    put(base + 2, 'Cylinder $c contribution or balance');
  }
  put(0x0297, 'Vehicle overspeed');
  put(0x0298, 'Engine oil over temperature');
  put(0x0299, 'Turbocharger or supercharger underboost');

  // ---- P03xx: ignition and misfire
  put(0x0300, 'Random or multiple cylinder misfire');
  for (var c = 1; c <= 12; c++) {
    put(0x0300 + c, 'Cylinder $c misfire');
  }
  put(0x0313, 'Misfire detected with low fuel');
  put(0x0314, 'Single cylinder misfire, cylinder not specified');
  put(0x0315, 'Crankshaft position system variation not learned');
  put(0x0316, 'Misfire detected on startup, first 1000 revolutions');
  put(0x0320, 'Ignition or distributor engine speed input circuit');
  run(0x0325, 'Knock sensor 1', circuit5);
  run(0x0330, 'Knock sensor 2', circuit5);
  run(0x0335, 'Crankshaft position sensor A', circuit5);
  run(0x0340, 'Camshaft position sensor A, bank 1,', circuit5);
  run(0x0345, 'Camshaft position sensor A, bank 2,', circuit5);
  put(0x0350, 'Ignition coil primary or secondary circuit');
  for (var c = 1; c <= 12; c++) {
    put(
        0x0350 + c,
        'Ignition coil ${String.fromCharCode(64 + c)} primary or secondary '
        'circuit (cylinder $c on most engines)');
  }
  run(0x0365, 'Camshaft position sensor B, bank 1,', circuit5);
  run(0x0385, 'Crankshaft position sensor B', circuit5);
  run(0x0390, 'Camshaft position sensor B, bank 2,', circuit5);

  // ---- P04xx: auxiliary emission controls
  put(0x0400, 'Exhaust gas recirculation flow');
  put(0x0401, 'Exhaust gas recirculation flow insufficient');
  put(0x0402, 'Exhaust gas recirculation flow excessive');
  put(0x0403, 'Exhaust gas recirculation control circuit');
  put(0x0404, 'Exhaust gas recirculation control circuit range or performance');
  put(0x0405, 'Exhaust gas recirculation sensor A circuit low');
  put(0x0406, 'Exhaust gas recirculation sensor A circuit high');
  put(0x0407, 'Exhaust gas recirculation sensor B circuit low');
  put(0x0408, 'Exhaust gas recirculation sensor B circuit high');
  put(0x0410, 'Secondary air injection system');
  put(0x0411, 'Secondary air injection system incorrect flow');
  put(0x0412, 'Secondary air injection switching valve A circuit');
  put(0x0413, 'Secondary air injection switching valve A circuit open');
  put(0x0414, 'Secondary air injection switching valve A circuit shorted');
  put(0x0418, 'Secondary air injection relay A circuit');
  for (final (base, bank) in const [(0x0420, 1), (0x0430, 2)]) {
    put(base, 'Catalyst efficiency below threshold, bank $bank');
    put(base + 1, 'Warm-up catalyst efficiency below threshold, bank $bank');
    put(base + 2, 'Main catalyst efficiency below threshold, bank $bank');
    put(base + 3, 'Heated catalyst efficiency below threshold, bank $bank');
    put(base + 4, 'Heated catalyst temperature below threshold, bank $bank');
  }
  put(0x0440, 'Evaporative emission system');
  put(0x0441, 'Evaporative emission system incorrect purge flow');
  put(0x0442, 'Evaporative emission system leak detected, small leak');
  put(0x0443, 'Evaporative emission purge control valve circuit');
  put(0x0444, 'Evaporative emission purge control valve circuit open');
  put(0x0445, 'Evaporative emission purge control valve circuit shorted');
  put(0x0446, 'Evaporative emission vent control circuit');
  put(0x0447, 'Evaporative emission vent control circuit open');
  put(0x0448, 'Evaporative emission vent control circuit shorted');
  put(0x0449, 'Evaporative emission vent valve or solenoid circuit');
  run(0x0450, 'Evaporative emission pressure sensor', circuit5);
  put(0x0455, 'Evaporative emission system leak detected, large leak');
  put(0x0456, 'Evaporative emission system leak detected, very small leak');
  put(0x0457,
      'Evaporative emission system leak detected, fuel cap loose or off');
  put(0x0458, 'Evaporative emission purge control valve circuit low');
  put(0x0459, 'Evaporative emission purge control valve circuit high');
  run(0x0460, 'Fuel level sensor A', circuit5);
  put(0x0480, 'Cooling fan 1 control circuit');
  put(0x0481, 'Cooling fan 2 control circuit');
  put(0x0482, 'Cooling fan 3 control circuit');
  put(0x0483, 'Cooling fan rationality check');
  put(0x0496, 'Evaporative emission system flow during a non-purge condition');
  put(0x0497, 'Evaporative emission system low purge flow');
  put(0x0498, 'Evaporative emission vent valve control circuit low');
  put(0x0499, 'Evaporative emission vent valve control circuit high');

  // ---- P05xx: speed, idle, auxiliary inputs
  put(0x0500, 'Vehicle speed sensor A');
  put(0x0501, 'Vehicle speed sensor A range or performance');
  put(0x0502, 'Vehicle speed sensor A circuit low');
  put(0x0503, 'Vehicle speed sensor A intermittent, erratic or high');
  put(0x0504, 'Brake switch A and B correlation');
  put(0x0505, 'Idle control system');
  put(0x0506, 'Idle control system: engine speed lower than expected');
  put(0x0507, 'Idle control system: engine speed higher than expected');
  put(0x0510, 'Closed throttle position switch');
  put(0x0512, 'Starter request circuit');
  put(0x0513, 'Incorrect immobilizer key');
  put(0x0515, 'Battery temperature sensor circuit');
  put(0x0520, 'Engine oil pressure sensor or switch circuit');
  put(0x0521, 'Engine oil pressure sensor or switch range or performance');
  put(0x0522, 'Engine oil pressure sensor or switch low');
  put(0x0523, 'Engine oil pressure sensor or switch high');
  put(0x0524, 'Engine oil pressure too low');
  run(0x0530, 'Air conditioning refrigerant pressure sensor A',
      circuit5.sublist(0, 4));
  put(0x0560, 'System voltage');
  put(0x0561, 'System voltage unstable');
  put(0x0562, 'System voltage low');
  put(0x0563, 'System voltage high');
  put(0x0571, 'Brake switch A circuit');

  // ---- P06xx: computer and output circuits
  put(0x0600, 'Serial communication link');
  put(0x0601, 'Control module memory checksum error');
  put(0x0602, 'Control module programming error');
  put(0x0603, 'Control module keep-alive memory error');
  put(0x0604, 'Control module random access memory error');
  put(0x0605, 'Control module read-only memory error');
  put(0x0606, 'Control module processor');
  put(0x0607, 'Control module performance');
  put(0x0615, 'Starter relay circuit');
  put(0x0616, 'Starter relay circuit low');
  put(0x0617, 'Starter relay circuit high');
  put(0x0620, 'Generator control circuit');
  put(0x0621, 'Generator lamp terminal circuit');
  put(0x0622, 'Generator field terminal circuit');
  put(0x0625, 'Generator field terminal circuit low');
  put(0x0626, 'Generator field terminal circuit high');
  run(0x0627, 'Fuel pump A', control3);
  put(0x0630, 'VIN not programmed or incompatible, engine computer');
  put(0x0638, 'Throttle actuator control range or performance, bank 1');
  put(0x0639, 'Throttle actuator control range or performance, bank 2');
  put(0x0641, 'Sensor reference voltage A circuit open');
  put(0x0642, 'Sensor reference voltage A circuit low');
  put(0x0643, 'Sensor reference voltage A circuit high');
  put(0x0645, 'Air conditioning clutch relay control circuit');
  put(0x0650, 'Malfunction indicator lamp control circuit');
  put(0x0651, 'Sensor reference voltage B circuit open');
  put(0x0652, 'Sensor reference voltage B circuit low');
  put(0x0653, 'Sensor reference voltage B circuit high');
  put(0x0685, 'Engine computer power relay control circuit open');
  put(0x0691, 'Cooling fan 1 control circuit low');
  put(0x0692, 'Cooling fan 1 control circuit high');
  put(0x0693, 'Cooling fan 2 control circuit low');
  put(0x0694, 'Cooling fan 2 control circuit high');

  // ---- P07xx to P09xx: transmission
  put(0x0700,
      'Transmission control system: the transmission computer has a code');
  put(0x0701, 'Transmission control system range or performance');
  put(0x0702, 'Transmission control system electrical');
  put(0x0703, 'Brake switch B circuit');
  run(0x0705, 'Transmission range sensor A', circuit5);
  run(0x0710, 'Transmission fluid temperature sensor A', circuit5);
  put(0x0715, 'Input or turbine speed sensor A circuit');
  put(0x0716, 'Input or turbine speed sensor A range or performance');
  put(0x0717, 'Input or turbine speed sensor A no signal');
  put(0x0718, 'Input or turbine speed sensor A intermittent');
  put(0x0719, 'Brake switch B circuit low');
  put(0x0720, 'Output speed sensor circuit');
  put(0x0721, 'Output speed sensor range or performance');
  put(0x0722, 'Output speed sensor no signal');
  put(0x0723, 'Output speed sensor intermittent');
  put(0x0725, 'Engine speed input circuit');
  put(0x0726, 'Engine speed input circuit range or performance');
  put(0x0727, 'Engine speed input circuit no signal');
  put(0x0728, 'Engine speed input circuit intermittent');
  put(0x0729, 'Gear 6 incorrect ratio');
  put(0x0730, 'Incorrect gear ratio');
  for (var g = 1; g <= 5; g++) {
    put(0x0730 + g, 'Gear $g incorrect ratio');
  }
  put(0x0736, 'Reverse incorrect ratio');
  put(0x0740, 'Torque converter clutch circuit');
  put(0x0741, 'Torque converter clutch performance or stuck off');
  put(0x0742, 'Torque converter clutch stuck on');
  put(0x0743, 'Torque converter clutch circuit electrical');
  put(0x0744, 'Torque converter clutch circuit intermittent');
  run(0x0745, 'Pressure control solenoid A', solenoid5);
  run(0x0750, 'Shift solenoid A', solenoid5);
  run(0x0755, 'Shift solenoid B', solenoid5);
  run(0x0760, 'Shift solenoid C', solenoid5);
  run(0x0765, 'Shift solenoid D', solenoid5);
  run(0x0770, 'Shift solenoid E', solenoid5);
  run(0x0775, 'Pressure control solenoid B', solenoid5);
  put(0x0780, 'Shift error');
  put(0x0781, '1-2 shift');
  put(0x0782, '2-3 shift');
  put(0x0783, '3-4 shift');
  put(0x0784, '4-5 shift');
  run(0x0795, 'Pressure control solenoid C', solenoid5);
  put(0x0801, 'Reverse inhibit control circuit');
  run(0x0840, 'Transmission fluid pressure sensor or switch A',
      circuit5.sublist(0, 4));
  put(0x0850, 'Park or neutral switch input circuit');
  put(0x0851, 'Park or neutral switch input circuit low');
  put(0x0852, 'Park or neutral switch input circuit high');
  put(0x0868, 'Transmission fluid pressure low');
  put(0x0890, 'Transmission computer power relay sense circuit low');
  run(0x0961, 'Pressure control solenoid A', [
    'control circuit range or performance',
    'control circuit low',
    'control circuit high',
  ]);
  run(0x0965, 'Pressure control solenoid B', [
    'control circuit range or performance',
    'control circuit low',
    'control circuit high',
  ]);
  run(0x0969, 'Pressure control solenoid C', [
    'control circuit range or performance',
    'control circuit low',
    'control circuit high',
  ]);
  put(0x0973, 'Shift solenoid A control circuit low');
  put(0x0974, 'Shift solenoid A control circuit high');
  put(0x0976, 'Shift solenoid B control circuit low');
  put(0x0977, 'Shift solenoid B control circuit high');

  // ---- P2xxx: generic, second range
  put(0x2096, 'Post-catalyst fuel trim too lean, bank 1');
  put(0x2097, 'Post-catalyst fuel trim too rich, bank 1');
  put(0x2098, 'Post-catalyst fuel trim too lean, bank 2');
  put(0x2099, 'Post-catalyst fuel trim too rich, bank 2');
  put(0x2101, 'Throttle actuator control motor circuit range or performance');
  put(0x2102, 'Throttle actuator control motor circuit low');
  put(0x2103, 'Throttle actuator control motor circuit high');
  put(0x2109, 'Throttle or pedal position sensor A minimum stop performance');
  put(0x2119, 'Throttle actuator control throttle body range or performance');
  put(0x2122, 'Throttle or pedal position sensor D circuit low');
  put(0x2123, 'Throttle or pedal position sensor D circuit high');
  put(0x2127, 'Throttle or pedal position sensor E circuit low');
  put(0x2128, 'Throttle or pedal position sensor E circuit high');
  put(0x2135, 'Throttle or pedal position sensors A and B voltage correlation');
  put(0x2138, 'Throttle or pedal position sensors D and E voltage correlation');
  put(0x2177, 'System too lean off idle, bank 1');
  put(0x2178, 'System too rich off idle, bank 1');
  put(0x2179, 'System too lean off idle, bank 2');
  put(0x2180, 'System too rich off idle, bank 2');
  put(0x2187, 'System too lean at idle, bank 1');
  put(0x2188, 'System too rich at idle, bank 1');
  put(0x2189, 'System too lean at idle, bank 2');
  put(0x2190, 'System too rich at idle, bank 2');
  put(0x2195, 'Oxygen sensor signal stuck lean, bank 1 sensor 1');
  put(0x2196, 'Oxygen sensor signal stuck rich, bank 1 sensor 1');
  put(0x2197, 'Oxygen sensor signal stuck lean, bank 2 sensor 1');
  put(0x2198, 'Oxygen sensor signal stuck rich, bank 2 sensor 1');
  put(0x2227, 'Barometric pressure sensor A circuit range or performance');
  put(0x2228, 'Barometric pressure sensor A circuit low');
  put(0x2229, 'Barometric pressure sensor A circuit high');
  put(0x2270, 'Oxygen sensor signal stuck lean, bank 1 sensor 2');
  put(0x2271, 'Oxygen sensor signal stuck rich, bank 1 sensor 2');
  put(0x2272, 'Oxygen sensor signal stuck lean, bank 2 sensor 2');
  put(0x2273, 'Oxygen sensor signal stuck rich, bank 2 sensor 2');
  put(0x2401, 'Evaporative emission leak detection pump control circuit low');
  put(0x2402, 'Evaporative emission leak detection pump control circuit high');
  put(0x2419, 'Evaporative emission switching valve control circuit low');
  put(0x2420, 'Evaporative emission switching valve control circuit high');
  put(0x2A00, 'Oxygen sensor circuit range or performance, bank 1 sensor 1');
  put(0x2A01, 'Oxygen sensor circuit range or performance, bank 1 sensor 2');
  put(0x2A03, 'Oxygen sensor circuit range or performance, bank 2 sensor 1');
  put(0x2A04, 'Oxygen sensor circuit range or performance, bank 2 sensor 2');

  // ---- U0xxx: network
  put(0x0001, 'High speed CAN communication bus', 'U');
  put(0x0073, 'Control module communication bus off', 'U');
  put(0x0100, 'Lost communication with the engine computer', 'U');
  put(0x0101, 'Lost communication with the transmission computer', 'U');
  put(0x0121, 'Lost communication with the anti-lock brake module', 'U');
  put(0x0122, 'Lost communication with the vehicle dynamics module', 'U');
  put(0x0140, 'Lost communication with the body control module', 'U');
  put(0x0155, 'Lost communication with the instrument cluster', 'U');
  put(0x0401, 'Invalid data received from the engine computer', 'U');
  put(0x0402, 'Invalid data received from the transmission computer', 'U');
  return t;
}
