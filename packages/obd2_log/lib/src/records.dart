/// The records of a session log. Each is one JSON object on one line, with
/// `t` naming its type and `ms` the time since the session started.
library;

/// Bump for changes an old reader would misread. Adding record types or
/// keys is not such a change: readers skip what they do not know.
const logFormatVersion = 1;

/// File name ending for session logs.
const logFileSuffix = '.obd.jsonl';

sealed class LogRecord {
  const LogRecord(this.ms);

  /// Milliseconds since the session started.
  final int ms;

  String get type;
  Map<String, Object?> toJson();

  /// Parses one decoded line. Unknown types are kept as [UnknownRecord] so
  /// rewriting a log does not lose them.
  static LogRecord fromJson(Map<String, Object?> j) {
    final ms = (j['ms'] as num?)?.toInt() ?? 0;
    Map<String, Object> values(Object? v) => v is Map
        ? {
            for (final e in v.entries)
              if (e.value != null) '${e.key}': e.value as Object
          }
        : const {};
    switch (j['t']) {
      case 'header':
        final a = (j['adapter'] as Map?) ?? const <String, Object?>{};
        return HeaderRecord(
          format: (j['format'] as num?)?.toInt() ?? 1,
          app: '${j['app'] ?? ''}',
          platform: '${j['platform'] ?? ''}',
          started: DateTime.tryParse('${j['started']}')?.toUtc() ??
              DateTime.utc(1970),
          utcOffsetMinutes: (j['utc_offset_min'] as num?)?.toInt() ?? 0,
          adapterName: '${a['name'] ?? ''}',
          adapterId: '${a['id'] ?? ''}',
          adapterKind: '${a['kind'] ?? ''}',
        );
      case 'info':
        return InfoRecord(ms, '${j['key']}', j['value']);
      case 'signals':
        return SignalsRecord(ms, {
          for (final e
              in ((j['defs'] as Map?) ?? const <String, Object?>{}).entries)
            '${e.key}': SignalInfo(
              label: '${(e.value as Map)['label'] ?? e.key}',
              unit: '${(e.value as Map)['unit'] ?? ''}',
              source: (e.value as Map)['src'] as String?,
            ),
        });
      case 'q':
        return QueryRecord(
          ms,
          tx: '${j['tx']}',
          rx: [for (final l in (j['rx'] as List?) ?? const <Object?>[]) '$l'],
          durMs: (j['dur'] as num?)?.toInt() ?? 0,
          error: j['err'] as String?,
          values: values(j['d']),
        );
      case 'dtc':
        return DtcRecord(ms, '${j['kind']}', {
          for (final e
              in ((j['codes'] as Map?) ?? const <String, Object?>{}).entries)
            '${e.key}': [for (final c in e.value as List) '$c'],
        });
      case 'freeze':
        return FreezeRecord(ms, '${j['dtc']}', values(j['d']));
      case 'gps':
        double? n(String k) => (j[k] as num?)?.toDouble();
        return GpsRecord(ms,
            lat: n('lat') ?? 0,
            lon: n('lon') ?? 0,
            altM: n('alt_m'),
            speedKmh: n('speed_kmh'),
            accuracyM: n('acc_m'),
            heading: n('heading'));
      case 'note':
        return NoteRecord(ms, '${j['text']}');
      case 'event':
        return EventRecord(ms, '${j['text']}');
      case 'end':
        return EndRecord(ms, '${j['reason']}');
    }
    return UnknownRecord(ms, Map.of(j));
  }
}

/// First line of every log.
class HeaderRecord extends LogRecord {
  const HeaderRecord({
    this.format = logFormatVersion,
    required this.app,
    required this.platform,
    required this.started,
    required this.utcOffsetMinutes,
    required this.adapterName,
    required this.adapterId,
    required this.adapterKind,
  }) : super(0);

  final int format;

  /// Name and version of what wrote the log.
  final String app;
  final String platform;

  /// UTC. Every `ms` counts from here.
  final DateTime started;

  /// The writer's local offset, so local time of day can be recovered.
  final int utcOffsetMinutes;
  final String adapterName;
  final String adapterId;
  final String adapterKind;

  @override
  String get type => 'header';
  @override
  Map<String, Object?> toJson() => {
        't': type,
        'format': format,
        'app': app,
        'platform': platform,
        'started': started.toUtc().toIso8601String(),
        'utc_offset_min': utcOffsetMinutes,
        'adapter': {'name': adapterName, 'id': adapterId, 'kind': adapterKind},
      };
}

/// A fact learned during the session: `elm_version`, `protocol`, `vin`...
class InfoRecord extends LogRecord {
  const InfoRecord(super.ms, this.key, this.value);
  final String key;
  final Object? value;

  @override
  String get type => 'info';
  @override
  Map<String, Object?> toJson() =>
      {'t': type, 'ms': ms, 'key': key, 'value': value};
}

class SignalInfo {
  const SignalInfo({required this.label, required this.unit, this.source});
  final String label;
  final String unit;

  /// The request that produces it (`010C`, `ATRV`).
  final String? source;
}

/// What the keys in later `d` maps mean, for the signals this car supports.
class SignalsRecord extends LogRecord {
  const SignalsRecord(super.ms, this.defs);
  final Map<String, SignalInfo> defs;

  @override
  String get type => 'signals';
  @override
  Map<String, Object?> toJson() => {
        't': type,
        'ms': ms,
        'defs': {
          for (final e in defs.entries)
            e.key: {
              'label': e.value.label,
              'unit': e.value.unit,
              if (e.value.source != null) 'src': e.value.source,
            },
        },
      };
}

/// One command and its reply: the raw lines as the adapter printed them and,
/// when the app could decode them, the values.
class QueryRecord extends LogRecord {
  const QueryRecord(
    super.ms, {
    required this.tx,
    required this.rx,
    required this.durMs,
    this.error,
    this.values = const {},
  });

  final String tx;
  final List<String> rx;

  /// Milliseconds from sending the command to the prompt.
  final int durMs;

  /// `NO DATA` and the like from the adapter, or `timeout`.
  final String? error;

  /// Decoded values by signal key; numbers, booleans or text.
  final Map<String, Object> values;

  @override
  String get type => 'q';
  @override
  Map<String, Object?> toJson() => {
        't': type,
        'ms': ms,
        'tx': tx,
        'rx': rx,
        'dur': durMs,
        if (error != null) 'err': error,
        if (values.isNotEmpty) 'd': values,
      };
}

/// Trouble codes as read at [ms]: `stored`, `pending` or `permanent`, by
/// ECU. An ECU with an empty list answered "none".
class DtcRecord extends LogRecord {
  const DtcRecord(super.ms, this.kind, this.codes);
  final String kind;
  final Map<String, List<String>> codes;

  Set<String> get all => {for (final l in codes.values) ...l};

  @override
  String get type => 'dtc';
  @override
  Map<String, Object?> toJson() =>
      {'t': type, 'ms': ms, 'kind': kind, 'codes': codes};
}

/// The engine's snapshot from the moment [dtc] was set.
class FreezeRecord extends LogRecord {
  const FreezeRecord(super.ms, this.dtc, this.values);
  final String dtc;
  final Map<String, Object> values;

  @override
  String get type => 'freeze';
  @override
  Map<String, Object?> toJson() =>
      {'t': type, 'ms': ms, 'dtc': dtc, 'd': values};
}

/// A position fix from the device's own GPS receiver, recorded only when
/// the user turned that on. Not from the car.
class GpsRecord extends LogRecord {
  const GpsRecord(super.ms,
      {required this.lat,
      required this.lon,
      this.altM,
      this.speedKmh,
      this.accuracyM,
      this.heading});

  /// Degrees, WGS 84.
  final double lat, lon;
  final double? altM;
  final double? speedKmh;

  /// Estimated horizontal error, meters.
  final double? accuracyM;

  /// Direction of travel, degrees clockwise from north.
  final double? heading;

  /// The parts that make sense as signals next to the car's own.
  Map<String, Object> get values => {
        if (speedKmh != null) 'gps_speed_kmh': speedKmh!,
        if (altM != null) 'gps_alt_m': altM!,
      };

  @override
  String get type => 'gps';
  @override
  Map<String, Object?> toJson() => {
        't': type,
        'ms': ms,
        'lat': lat,
        'lon': lon,
        if (altM != null) 'alt_m': altM,
        if (speedKmh != null) 'speed_kmh': speedKmh,
        if (accuracyM != null) 'acc_m': accuracyM,
        if (heading != null) 'heading': heading,
      };
}

/// A marker the driver added ("stumble pulling away").
class NoteRecord extends LogRecord {
  const NoteRecord(super.ms, this.text);
  final String text;

  @override
  String get type => 'note';
  @override
  Map<String, Object?> toJson() => {'t': type, 'ms': ms, 'text': text};
}

/// Something the app did or noticed: connection phases, PIDs dropped.
class EventRecord extends LogRecord {
  const EventRecord(super.ms, this.text);
  final String text;

  @override
  String get type => 'event';
  @override
  Map<String, Object?> toJson() => {'t': type, 'ms': ms, 'text': text};
}

/// Last line of a log that was closed properly.
class EndRecord extends LogRecord {
  const EndRecord(super.ms, this.reason);
  final String reason;

  @override
  String get type => 'end';
  @override
  Map<String, Object?> toJson() => {'t': type, 'ms': ms, 'reason': reason};
}

/// A record type this version does not know.
class UnknownRecord extends LogRecord {
  const UnknownRecord(super.ms, this.json);
  final Map<String, Object?> json;

  @override
  String get type => '${json['t']}';
  @override
  Map<String, Object?> toJson() => json;
}
