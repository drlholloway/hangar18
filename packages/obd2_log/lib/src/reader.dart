import 'dart:convert';
import 'dart:io';

import 'records.dart';

/// A session log in memory.
class SessionLog {
  SessionLog(this.records, {this.badLines = 0});

  /// Parses log text. Lines that are not JSON objects (a final line cut off
  /// by a crash) are counted in [badLines] and skipped.
  factory SessionLog.parse(String text) {
    final records = <LogRecord>[];
    var bad = 0;
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      try {
        final j = jsonDecode(line);
        if (j is Map<String, Object?>) {
          records.add(LogRecord.fromJson(j));
          continue;
        }
      } on FormatException {
        // fall through
      } on TypeError {
        // a known record type with a malformed field
      }
      bad++;
    }
    return SessionLog(records, badLines: bad);
  }

  static Future<SessionLog> read(File file) async =>
      SessionLog.parse(await file.readAsString());

  final List<LogRecord> records;
  final int badLines;

  HeaderRecord? get header =>
      records.isNotEmpty && records.first is HeaderRecord
          ? records.first as HeaderRecord
          : null;

  Iterable<T> of<T extends LogRecord>() => records.whereType<T>();

  /// The latest value recorded under an info [key].
  Object? info(String key) {
    Object? v;
    for (final r in of<InfoRecord>()) {
      if (r.key == key) v = r.value;
    }
    return v;
  }

  /// Signal definitions, merged in order of appearance.
  Map<String, SignalInfo> get signals =>
      {for (final r in of<SignalsRecord>()) ...r.defs};

  /// Every decoded value with its time, whatever it came from: replies
  /// from the car and, if recorded, GPS fixes.
  Iterable<({int ms, Map<String, Object> values})> get samples sync* {
    for (final r in records) {
      switch (r) {
        case QueryRecord() when r.values.isNotEmpty:
          yield (ms: r.ms, values: r.values);
        case GpsRecord() when r.values.isNotEmpty:
          yield (ms: r.ms, values: r.values);
        default:
      }
    }
  }

  Duration get duration =>
      Duration(milliseconds: records.isEmpty ? 0 : records.last.ms);

  String toText() => records.map((r) => '${jsonEncode(r.toJson())}\n').join();
}
