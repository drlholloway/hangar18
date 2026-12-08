import 'reader.dart';
import 'records.dart';

/// The decoded values as CSV: one row per reply that carried values, one
/// column per signal, time in seconds first. With [fill], each row repeats
/// the last known value of every other signal, which suits spreadsheets and
/// plotting; without it cells are empty unless that row measured them.
String toCsv(SessionLog log, {bool fill = false}) {
  // GPS rows also carry the position, which is not a signal elsewhere.
  final rows = <({int ms, Map<String, Object> values})>[
    for (final r in log.records)
      if (r is QueryRecord && r.values.isNotEmpty)
        (ms: r.ms, values: r.values)
      else if (r is GpsRecord)
        (ms: r.ms, values: {'gps_lat': r.lat, 'gps_lon': r.lon, ...r.values}),
  ];
  final keys = <String>[];
  final seen = <String>{};
  for (final r in rows) {
    for (final k in r.values.keys) {
      if (seen.add(k)) keys.add(k);
    }
  }
  final units = log.signals;
  String cell(Object? v) {
    if (v == null) return '';
    final s = '$v';
    return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final out = StringBuffer()
    ..writeln([
      'time_s',
      for (final k in keys)
        cell(units[k]?.unit.isNotEmpty ?? false ? '$k (${units[k]!.unit})' : k),
    ].join(','));
  final last = <String, Object>{};
  for (final r in rows) {
    last.addAll(r.values);
    final row = fill ? last : r.values;
    out.writeln([
      (r.ms / 1000).toStringAsFixed(3),
      for (final k in keys) cell(row[k]),
    ].join(','));
  }
  return out.toString();
}
