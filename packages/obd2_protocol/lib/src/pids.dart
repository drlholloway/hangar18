/// Service 01 / 02 parameter table: what each PID is called, how often it is
/// worth polling, and how its bytes become numbers.
///
/// Values stay in the units the standard uses (km/h, degrees Celsius, kPa);
/// conversion to anything else is a display concern.
library;

import 'hex.dart';

/// How often the logger asks for a PID.
enum PollRate {
  /// Every cycle: things that move with the throttle.
  fast,

  /// One slow PID per cycle, in rotation: temperatures, levels, totals.
  slow,

  /// Once per connection: facts that do not change while driving.
  once,
}

/// One named value a PID decodes to.
class SignalDef {
  const SignalDef(this.key, this.label, this.unit, {this.decimals = 0});

  /// Stable identifier used in logs (`rpm`, `coolant_c`). Renaming one breaks
  /// comparisons across old logs; say so in the changelog.
  final String key;
  final String label;

  /// Unit symbol, empty for counts, codes and text.
  final String unit;
  final int decimals;
}

typedef PidDecoder = Map<String, Object> Function(List<int> d);

class PidDef {
  const PidDef(
      this.pid, this.name, this.bytes, this.rate, this.signals, this._decode);

  final int pid;
  final String name;

  /// Data bytes after the PID byte.
  final int bytes;
  final PollRate rate;
  final List<SignalDef> signals;
  final PidDecoder _decode;

  /// The service 01 request, `010C`.
  String get request => '01${hexByte(pid)}';

  /// Decodes the data bytes that follow the PID. Returns null when there are
  /// too few of them.
  Map<String, Object>? decode(List<int> data) =>
      data.length < bytes ? null : _decode(data);
}

double _pct(int a) => _r(a * 100 / 255, 1);
double _trim(int a) => _r((a - 128) * 100 / 128, 1);
int _u16(List<int> d, [int i = 0]) => (d[i] << 8) | d[i + 1];
double _r(num v, int places) => double.parse(v.toStringAsFixed(places));

PidDef _percent(int pid, String key, String label,
        [PollRate rate = PollRate.slow]) =>
    PidDef(pid, label, 1, rate, [SignalDef(key, label, '%', decimals: 1)],
        (d) => {key: _pct(d[0])});

PidDef _trimPid(int pid, String key, String label, PollRate rate) => PidDef(
    pid,
    label,
    1,
    rate,
    [SignalDef(key, label, '%', decimals: 1)],
    (d) => {key: _trim(d[0])});

PidDef _temp(int pid, String key, String label) => PidDef(pid, label, 1,
    PollRate.slow, [SignalDef(key, label, '°C')], (d) => {key: d[0] - 40});

PidDef _count(int pid, String key, String label, String unit,
        [PollRate rate = PollRate.once]) =>
    PidDef(pid, label, 2, rate, [SignalDef(key, label, unit)],
        (d) => {key: _u16(d)});

/// Narrow-band oxygen sensor: voltage and the short-term trim tied to it.
PidDef _o2(int pid, String id, String where, PollRate rate) =>
    PidDef(pid, 'O2 sensor $where', 2, rate, [
      SignalDef('o2_${id}_v', 'O2 $where voltage', 'V', decimals: 3),
      SignalDef('o2_${id}_trim', 'O2 $where trim', '%', decimals: 1),
    ], (d) {
      return {
        'o2_${id}_v': _r(d[0] / 200, 3),
        if (d[1] != 0xFF) 'o2_${id}_trim': _trim(d[1]),
      };
    });

/// Wide-band sensor, voltage form (PIDs 24 to 2B).
PidDef _wbV(int pid, String id, String where, PollRate rate) =>
    PidDef(pid, 'Wideband O2 $where', 4, rate, [
      SignalDef('wb_${id}_lambda', 'Lambda $where', 'λ', decimals: 3),
      SignalDef('wb_${id}_v', 'Wideband $where voltage', 'V', decimals: 3),
    ], (d) {
      return {
        'wb_${id}_lambda': _r(_u16(d) * 2 / 65536, 3),
        'wb_${id}_v': _r(_u16(d, 2) * 8 / 65536, 3),
      };
    });

/// Wide-band sensor, pump-current form (PIDs 34 to 3B).
PidDef _wbI(int pid, String id, String where, PollRate rate) =>
    PidDef(pid, 'Wideband O2 $where', 4, rate, [
      SignalDef('wb_${id}_lambda', 'Lambda $where', 'λ', decimals: 3),
      SignalDef('wb_${id}_ma', 'Wideband $where current', 'mA', decimals: 2),
    ], (d) {
      return {
        'wb_${id}_lambda': _r(_u16(d) * 2 / 65536, 3),
        'wb_${id}_ma': _r(_u16(d, 2) / 256 - 128, 2),
      };
    });

PidDef _catTemp(int pid, String id, String where) => PidDef(
    pid,
    'Catalyst temperature $where',
    2,
    PollRate.slow,
    [SignalDef('cat_${id}_c', 'Catalyst $where', '°C', decimals: 1)],
    (d) => {'cat_${id}_c': _r(_u16(d) / 10 - 40, 1)});

const _sensors = [
  'b1s1',
  'b1s2',
  'b1s3',
  'b1s4',
  'b2s1',
  'b2s2',
  'b2s3',
  'b2s4'
];
const _where = ['B1S1', 'B1S2', 'B1S3', 'B1S4', 'B2S1', 'B2S2', 'B2S3', 'B2S4'];

/// Upstream sensors (sensor 1 of each bank) are the ones fueling follows.
PollRate _o2Rate(int i) => i == 0 || i == 4 ? PollRate.fast : PollRate.slow;

const _fuelSystem = {
  0: 'off',
  1: 'open loop (not warm)',
  2: 'closed loop',
  4: 'open loop (load or decel)',
  8: 'open loop (fault)',
  16: 'closed loop (feedback fault)',
};

const _fuelTypes = [
  'not available', 'gasoline', 'methanol', 'ethanol', 'diesel', 'LPG', 'CNG',
  'propane', 'electric', 'bifuel gasoline', 'bifuel methanol',
  'bifuel ethanol', 'bifuel LPG', 'bifuel CNG', 'bifuel propane',
  'bifuel electric', 'bifuel electric and combustion', 'hybrid gasoline',
  'hybrid ethanol', 'hybrid diesel', 'hybrid electric',
  'hybrid electric and combustion', 'hybrid regenerative', 'bifuel diesel', //
];

const _sparkMonitors = [
  'catalyst', 'heated catalyst', 'evaporative system', 'secondary air',
  'A/C refrigerant', 'oxygen sensor', 'oxygen sensor heater', 'EGR / VVT', //
];
const _dieselMonitors = [
  'NMHC catalyst', 'NOx / SCR', 'reserved', 'boost pressure', 'reserved',
  'exhaust gas sensor', 'PM filter', 'EGR / VVT', //
];

Map<String, Object> _monitorStatus(List<int> d) {
  final diesel = d[1] & 0x08 != 0;
  final names = diesel ? _dieselMonitors : _sparkMonitors;
  final incomplete = <String>[
    if (d[1] & 0x01 != 0 && d[1] & 0x10 != 0) 'misfire',
    if (d[1] & 0x02 != 0 && d[1] & 0x20 != 0) 'fuel system',
    if (d[1] & 0x04 != 0 && d[1] & 0x40 != 0) 'components',
    for (var i = 0; i < 8; i++)
      if (d[2] & (1 << i) != 0 && d[3] & (1 << i) != 0) names[i],
  ];
  return {
    'mil': d[0] & 0x80 != 0,
    'dtc_count': d[0] & 0x7F,
    'ignition_type': diesel ? 'compression' : 'spark',
    'monitors_incomplete': incomplete.join(', '),
  };
}

/// Every PID the app knows how to decode, in PID order.
final List<PidDef> knownPids = List.unmodifiable(<PidDef>[
  PidDef(
      0x01,
      'Monitor status',
      4,
      PollRate.slow,
      const [
        SignalDef('mil', 'Check engine light', ''),
        SignalDef('dtc_count', 'Stored codes', ''),
        SignalDef('ignition_type', 'Ignition type', ''),
        SignalDef('monitors_incomplete', 'Monitors not ready', ''),
      ],
      _monitorStatus),
  PidDef(0x03, 'Fuel system status', 2, PollRate.slow, const [
    SignalDef('fuel_system_1', 'Fuel system 1', ''),
    SignalDef('fuel_system_2', 'Fuel system 2', ''),
  ], (d) {
    return {
      'fuel_system_1': _fuelSystem[d[0]] ?? 'code ${d[0]}',
      if (d[1] != 0) 'fuel_system_2': _fuelSystem[d[1]] ?? 'code ${d[1]}',
    };
  }),
  _percent(0x04, 'load_pct', 'Engine load', PollRate.fast),
  _temp(0x05, 'coolant_c', 'Coolant temperature'),
  _trimPid(0x06, 'stft_b1', 'Short-term fuel trim B1', PollRate.fast),
  _trimPid(0x07, 'ltft_b1', 'Long-term fuel trim B1', PollRate.slow),
  _trimPid(0x08, 'stft_b2', 'Short-term fuel trim B2', PollRate.fast),
  _trimPid(0x09, 'ltft_b2', 'Long-term fuel trim B2', PollRate.slow),
  PidDef(
      0x0A,
      'Fuel pressure',
      1,
      PollRate.slow,
      const [SignalDef('fuel_kpa', 'Fuel pressure', 'kPa')],
      (d) => {'fuel_kpa': d[0] * 3}),
  PidDef(
      0x0B,
      'Intake manifold pressure',
      1,
      PollRate.fast,
      const [SignalDef('map_kpa', 'Manifold pressure', 'kPa')],
      (d) => {'map_kpa': d[0]}),
  PidDef(
      0x0C,
      'Engine speed',
      2,
      PollRate.fast,
      const [SignalDef('rpm', 'Engine speed', 'rpm')],
      (d) => {'rpm': _r(_u16(d) / 4, 0)}),
  PidDef(
      0x0D,
      'Vehicle speed',
      1,
      PollRate.fast,
      const [SignalDef('speed_kmh', 'Speed', 'km/h')],
      (d) => {'speed_kmh': d[0]}),
  PidDef(
      0x0E,
      'Timing advance',
      1,
      PollRate.fast,
      const [SignalDef('timing_deg', 'Timing advance', '°', decimals: 1)],
      (d) => {'timing_deg': d[0] / 2 - 64}),
  _temp(0x0F, 'intake_c', 'Intake air temperature'),
  PidDef(
      0x10,
      'Mass air flow',
      2,
      PollRate.fast,
      const [SignalDef('maf_gs', 'Mass air flow', 'g/s', decimals: 2)],
      (d) => {'maf_gs': _u16(d) / 100}),
  _percent(0x11, 'throttle_pct', 'Throttle position', PollRate.fast),
  for (var i = 0; i < 8; i++) _o2(0x14 + i, _sensors[i], _where[i], _o2Rate(i)),
  PidDef(
      0x1C,
      'OBD standard',
      1,
      PollRate.once,
      const [SignalDef('obd_standard', 'OBD standard code', '')],
      (d) => {'obd_standard': d[0]}),
  _count(0x1F, 'run_time_s', 'Run time since start', 's', PollRate.slow),
  _count(0x21, 'mil_distance_km', 'Distance with check engine light', 'km'),
  PidDef(
      0x22,
      'Fuel rail pressure (vacuum referenced)',
      2,
      PollRate.slow,
      const [
        SignalDef('rail_rel_kpa', 'Fuel rail pressure', 'kPa', decimals: 1)
      ],
      (d) => {'rail_rel_kpa': _r(_u16(d) * 0.079, 1)}),
  PidDef(
      0x23,
      'Fuel rail gauge pressure',
      2,
      PollRate.slow,
      const [SignalDef('rail_kpa', 'Fuel rail gauge pressure', 'kPa')],
      (d) => {'rail_kpa': _u16(d) * 10}),
  for (var i = 0; i < 8; i++)
    _wbV(0x24 + i, _sensors[i], _where[i], _o2Rate(i)),
  _percent(0x2C, 'egr_cmd_pct', 'Commanded EGR'),
  _trimPid(0x2D, 'egr_err_pct', 'EGR error', PollRate.slow),
  _percent(0x2E, 'evap_purge_pct', 'Commanded evaporative purge'),
  _percent(0x2F, 'fuel_level_pct', 'Fuel level'),
  PidDef(
      0x30,
      'Warm-ups since codes cleared',
      1,
      PollRate.once,
      const [SignalDef('warmups_since_clear', 'Warm-ups since clear', '')],
      (d) => {'warmups_since_clear': d[0]}),
  _count(0x31, 'clear_distance_km', 'Distance since codes cleared', 'km'),
  PidDef(
      0x32,
      'Evaporative system vapor pressure',
      2,
      PollRate.slow,
      const [SignalDef('evap_pa', 'Evap vapor pressure', 'Pa', decimals: 2)],
      (d) => {'evap_pa': _u16(d).toSigned(16) / 4}),
  PidDef(
      0x33,
      'Barometric pressure',
      1,
      PollRate.slow,
      const [SignalDef('baro_kpa', 'Barometric pressure', 'kPa')],
      (d) => {'baro_kpa': d[0]}),
  for (var i = 0; i < 8; i++)
    _wbI(0x34 + i, _sensors[i], _where[i], _o2Rate(i)),
  _catTemp(0x3C, 'b1s1', 'B1S1'),
  _catTemp(0x3D, 'b2s1', 'B2S1'),
  _catTemp(0x3E, 'b1s2', 'B1S2'),
  _catTemp(0x3F, 'b2s2', 'B2S2'),
  PidDef(
      0x42,
      'Control module voltage',
      2,
      PollRate.slow,
      const [SignalDef('module_v', 'Control module voltage', 'V', decimals: 2)],
      (d) => {'module_v': _r(_u16(d) / 1000, 3)}),
  PidDef(
      0x43,
      'Absolute load',
      2,
      PollRate.slow,
      const [SignalDef('abs_load_pct', 'Absolute load', '%', decimals: 1)],
      (d) => {'abs_load_pct': _r(_u16(d) * 100 / 255, 1)}),
  PidDef(
      0x44,
      'Commanded air-fuel equivalence ratio',
      2,
      PollRate.fast,
      const [SignalDef('lambda_cmd', 'Commanded lambda', 'λ', decimals: 3)],
      (d) => {'lambda_cmd': _r(_u16(d) * 2 / 65536, 3)}),
  _percent(0x45, 'throttle_rel_pct', 'Relative throttle position'),
  _temp(0x46, 'ambient_c', 'Ambient air temperature'),
  _percent(0x47, 'throttle_b_pct', 'Throttle position B'),
  _percent(0x48, 'throttle_c_pct', 'Throttle position C'),
  _percent(0x49, 'pedal_d_pct', 'Accelerator pedal D', PollRate.fast),
  _percent(0x4A, 'pedal_e_pct', 'Accelerator pedal E'),
  _percent(0x4B, 'pedal_f_pct', 'Accelerator pedal F'),
  _percent(0x4C, 'throttle_cmd_pct', 'Commanded throttle', PollRate.fast),
  _count(0x4D, 'mil_time_min', 'Run time with check engine light', 'min'),
  _count(0x4E, 'clear_time_min', 'Time since codes cleared', 'min'),
  PidDef(
      0x51,
      'Fuel type',
      1,
      PollRate.once,
      const [SignalDef('fuel_type', 'Fuel type', '')],
      (d) => {
            'fuel_type':
                d[0] < _fuelTypes.length ? _fuelTypes[d[0]] : 'code ${d[0]}'
          }),
  _percent(0x52, 'ethanol_pct', 'Ethanol in fuel'),
  PidDef(
      0x59,
      'Fuel rail absolute pressure',
      2,
      PollRate.slow,
      const [SignalDef('rail_abs_kpa', 'Fuel rail absolute pressure', 'kPa')],
      (d) => {'rail_abs_kpa': _u16(d) * 10}),
  _percent(0x5A, 'pedal_rel_pct', 'Relative accelerator pedal'),
  _percent(0x5B, 'hybrid_battery_pct', 'Hybrid battery remaining life'),
  _temp(0x5C, 'oil_c', 'Engine oil temperature'),
  PidDef(
      0x5D,
      'Fuel injection timing',
      2,
      PollRate.slow,
      const [SignalDef('injection_deg', 'Injection timing', '°', decimals: 2)],
      (d) => {'injection_deg': _r(_u16(d) / 128 - 210, 2)}),
  PidDef(
      0x5E,
      'Fuel rate',
      2,
      PollRate.fast,
      const [SignalDef('fuel_rate_lph', 'Fuel rate', 'L/h', decimals: 2)],
      (d) => {'fuel_rate_lph': _u16(d) / 20}),
  PidDef(
      0x61,
      'Driver demand torque',
      1,
      PollRate.slow,
      const [SignalDef('torque_demand_pct', 'Driver demand torque', '%')],
      (d) => {'torque_demand_pct': d[0] - 125}),
  PidDef(
      0x62,
      'Actual engine torque',
      1,
      PollRate.fast,
      const [SignalDef('torque_pct', 'Engine torque', '%')],
      (d) => {'torque_pct': d[0] - 125}),
  PidDef(
      0x63,
      'Engine reference torque',
      2,
      PollRate.once,
      const [SignalDef('torque_ref_nm', 'Reference torque', 'N·m')],
      (d) => {'torque_ref_nm': _u16(d)}),
]);

final Map<int, PidDef> pidTable =
    Map.unmodifiable({for (final p in knownPids) p.pid: p});

/// Signals that do not come from a PID. `adapter_v` is the adapter's own
/// reading of the voltage at the diagnostic connector (`ATRV`).
const adapterVoltage =
    SignalDef('adapter_v', 'Battery voltage at connector', 'V', decimals: 1);

/// From the phone's GPS receiver, when the user has turned that on.
const gpsSignals = [
  SignalDef('gps_speed_kmh', 'GPS speed', 'km/h', decimals: 1),
  SignalDef('gps_alt_m', 'Altitude', 'm'),
];

/// Every signal key the decoders can produce.
final Map<String, SignalDef> signalTable = Map.unmodifiable({
  for (final p in knownPids)
    for (final s in p.signals) s.key: s,
  adapterVoltage.key: adapterVoltage,
  for (final s in gpsSignals) s.key: s,
});

/// The "supported PIDs" requests: 00 covers 01 to 20, 20 covers 21 to 40...
bool isSupportBitmapPid(int pid) => pid % 0x20 == 0 && pid <= 0xC0;
