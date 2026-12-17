import 'package:obd2_protocol/obd2_protocol.dart' show describeDtc;

import 'reader.dart';
import 'records.dart';

/// Statistics for one numeric signal.
class SignalStats {
  SignalStats(this.key);
  final String key;
  int count = 0;
  double min = double.infinity;
  double max = double.negativeInfinity;
  double _sum = 0;
  late double first;
  late double last;
  int firstMs = 0;
  int lastMs = 0;
  int minMs = 0;
  int maxMs = 0;

  double get mean => count == 0 ? double.nan : _sum / count;

  void add(double v, int ms) {
    if (count == 0) {
      first = v;
      firstMs = ms;
    }
    last = v;
    lastMs = ms;
    if (v < min) {
      min = v;
      minMs = ms;
    }
    if (v > max) {
      max = v;
      maxMs = ms;
    }
    _sum += v;
    count++;
  }

  Map<String, Object?> toJson() => {
        'n': count,
        'min': min,
        'min_at_s': minMs / 1000,
        'mean': double.parse(mean.toStringAsFixed(3)),
        'max': max,
        'max_at_s': maxMs / 1000,
        'first': first,
        'last': last,
      };
}

/// One change of a text or boolean signal.
typedef Transition = ({int ms, String value});

/// A digest of a session log: enough to see what the car was doing and
/// where to look, without reading every line.
class SessionSummary {
  SessionSummary(SessionLog log)
      : header = log.header,
        duration = log.duration,
        badLines = log.badLines,
        signals = log.signals,
        closedCleanly = log.of<EndRecord>().isNotEmpty,
        endReason = log.of<EndRecord>().lastOrNull?.reason {
    for (final r in log.records) {
      switch (r) {
        case InfoRecord():
          info[r.key] = r.value;
        case QueryRecord():
          queries++;
          if (r.error != null) {
            errors[r.error!] = (errors[r.error!] ?? 0) + 1;
            (errorsByCommand[r.tx] ??= {})
                .update(r.error!, (n) => n + 1, ifAbsent: () => 1);
          }
          if (r.durMs > slowestMs) {
            slowestMs = r.durMs;
            slowestTx = r.tx;
          }
          _durSum += r.durMs;
          // Anything the car answered counts, decoded or not: a reply
          // nobody has a definition for still shows the link was alive.
          // The adapter's own commands say nothing about the car.
          if (r.error == null &&
              r.rx.isNotEmpty &&
              !r.tx.toUpperCase().startsWith('AT')) {
            final gap = r.ms - _lastDataMs;
            if (_lastDataMs >= 0 && gap > longestGapMs) {
              longestGapMs = gap;
              longestGapAtMs = _lastDataMs;
            }
            _lastDataMs = r.ms;
          }
          for (final e in r.values.entries) {
            final v = e.value;
            if (e.key == 'fuel_system_1') _fuelSystem = '$v';
            if (v is num) {
              _latest[e.key] = v.toDouble();
              if (trimKeys.contains(e.key)) {
                final c = _condition();
                if (c != null) {
                  ((trimsByCondition[c] ??= {})[e.key] ??= SignalStats(e.key))
                      .add(v.toDouble(), r.ms);
                }
              }
              (numeric[e.key] ??= SignalStats(e.key)).add(v.toDouble(), r.ms);
            } else {
              final t = text[e.key] ??= [];
              if (t.isEmpty || t.last.value != '$v') {
                t.add((ms: r.ms, value: '$v'));
              }
            }
          }
        case GpsRecord():
          gpsFixes++;
          for (final e in r.values.entries) {
            (numeric[e.key] ??= SignalStats(e.key))
                .add((e.value as num).toDouble(), r.ms);
          }
        case DtcRecord():
          final seen = dtcs[r.kind] ??= {};
          for (final e in r.codes.entries) {
            for (final c in e.value) {
              seen.putIfAbsent(c, () => (ms: r.ms, ecu: e.key));
            }
          }
        case FreezeRecord():
          freezeFrames[r.dtc] = r.values;
        case NoteRecord():
          notes.add(r);
        case EventRecord():
          events.add(r);
        default:
          break;
      }
    }
  }

  final HeaderRecord? header;
  final Duration duration;
  final int badLines;
  final bool closedCleanly;
  final String? endReason;
  final Map<String, SignalInfo> signals;
  final info = <String, Object?>{};
  final numeric = <String, SignalStats>{};
  final text = <String, List<Transition>>{};

  /// kind -> code -> when it was first read and from which ECU.
  final dtcs = <String, Map<String, ({int ms, String ecu})>>{};
  final freezeFrames = <String, Map<String, Object>>{};

  static const trimKeys = ['stft_b1', 'ltft_b1', 'stft_b2', 'ltft_b2'];

  /// Operating conditions, in the order they are reported.
  static const conditions = [
    'open loop',
    'warming up',
    'idle',
    'cruise',
    'high load',
  ];

  /// Fuel trims split by what the engine was doing when each was read:
  /// condition -> trim key -> statistics. Where a mixture fault shows (idle
  /// only, under load only, everywhere) is most of the diagnosis.
  final trimsByCondition = <String, Map<String, SignalStats>>{};
  final _latest = <String, double>{};
  String? _fuelSystem;

  /// What the engine was doing, from the latest values of the other
  /// signals. Null until engine speed is known.
  String? _condition() {
    final rpm = _latest['rpm'];
    if (rpm == null || rpm < 300) return null;
    final fs = _fuelSystem;
    if (fs != null && !fs.startsWith('closed loop')) return 'open loop';
    final coolant = _latest['coolant_c'];
    if (coolant != null && coolant < 70) return 'warming up';
    if ((_latest['load_pct'] ?? 0) >= 70) return 'high load';
    if ((_latest['speed_kmh'] ?? 0) < 3 && rpm < 1200) return 'idle';
    return 'cruise';
  }

  /// Position fixes recorded from the device's GPS.
  var gpsFixes = 0;
  final notes = <NoteRecord>[];
  final events = <EventRecord>[];
  final errors = <String, int>{};
  final errorsByCommand = <String, Map<String, int>>{};
  int queries = 0;
  int slowestMs = 0;
  String? slowestTx;
  int longestGapMs = 0;
  int longestGapAtMs = 0;
  int _durSum = 0;
  int _lastDataMs = -1;

  double get meanReplyMs => queries == 0 ? 0 : _durSum / queries;

  Map<String, Object?> toJson() => {
        'started': header?.started.toIso8601String(),
        'utc_offset_min': header?.utcOffsetMinutes,
        'duration_s': duration.inMilliseconds / 1000,
        'app': header?.app,
        'platform': header?.platform,
        'adapter': header == null
            ? null
            : {'name': header!.adapterName, 'kind': header!.adapterKind},
        'closed_cleanly': closedCleanly,
        'end_reason': endReason,
        'unreadable_lines': badLines,
        'info': info,
        'trouble_codes': {
          for (final k in dtcs.entries)
            k.key: {
              for (final c in k.value.entries)
                c.key: {'first_seen_s': c.value.ms / 1000, 'ecu': c.value.ecu},
            },
        },
        'freeze_frames': freezeFrames,
        'signals': {
          for (final s in numeric.values)
            s.key: {'unit': signals[s.key]?.unit ?? '', ...s.toJson()},
        },
        'states': {
          for (final e in text.entries)
            e.key: [
              for (final t in e.value) {'s': t.ms / 1000, 'value': t.value},
            ],
        },
        'fuel_trim_by_condition': {
          for (final c in conditions)
            if (trimsByCondition[c] != null)
              c: {
                for (final s in trimsByCondition[c]!.values)
                  s.key: {
                    'n': s.count,
                    'min': s.min,
                    'mean': double.parse(s.mean.toStringAsFixed(2)),
                    'max': s.max,
                  },
              },
        },
        'notes': [
          for (final n in notes) {'s': n.ms / 1000, 'text': n.text},
        ],
        'events': [
          for (final e in events) {'s': e.ms / 1000, 'text': e.text},
        ],
        'queries': queries,
        'mean_reply_ms': double.parse(meanReplyMs.toStringAsFixed(1)),
        'slowest_reply': {'ms': slowestMs, 'tx': slowestTx},
        'longest_gap': {
          's': longestGapMs / 1000,
          'at_s': longestGapAtMs / 1000,
        },
        'errors': errors,
        'errors_by_command': errorsByCommand,
      };

  /// Plain-text report.
  String toText() {
    final b = StringBuffer();
    final h = header;
    if (h != null) {
      final local = h.started.add(Duration(minutes: h.utcOffsetMinutes));
      final sign = h.utcOffsetMinutes < 0 ? '-' : '+';
      final off = h.utcOffsetMinutes.abs();
      b.writeln('Session   ${_stamp(local)} '
          '(UTC$sign${_two(off ~/ 60)}:${_two(off % 60)}), '
          '${formatClock(duration.inMilliseconds)} long');
      b.writeln('Written   by ${h.app} on ${h.platform}');
      b.writeln('Adapter   ${h.adapterName} (${h.adapterKind})'
          '${info['elm_version'] != null ? ', ${info['elm_version']}' : ''}');
    } else {
      b.writeln('Session   no header; ${formatClock(duration.inMilliseconds)}');
    }
    if (info['protocol'] != null) b.writeln('Protocol  ${info['protocol']}');
    if (info['vin'] != null) b.writeln('VIN       ${info['vin']}');
    if (info['ecus'] != null) b.writeln('ECUs      ${_list(info['ecus'])}');
    b.writeln(closedCleanly
        ? 'Ended     $endReason'
        : 'Ended     without an end record (app killed or still recording)');
    if (badLines > 0) b.writeln('Warning   $badLines unreadable line(s)');

    b.writeln('\nTrouble codes');
    if (dtcs.values.every((m) => m.isEmpty)) {
      b.writeln(dtcs.isEmpty ? '  not read' : '  none');
    }
    for (final k in dtcs.entries) {
      for (final c in k.value.entries) {
        b.writeln('  ${c.key}  ${k.key.padRight(9)} '
            '${c.value.ecu.isEmpty ? '' : 'ECU ${c.value.ecu}, '}'
            'first read at ${formatClock(c.value.ms)}');
        final vin = info['vin'];
        final meaning = describeDtc(c.key, vin: vin is String ? vin : null);
        if (meaning != null) b.writeln('         $meaning');
      }
    }
    for (final f in freezeFrames.entries) {
      b.writeln('  Freeze frame for ${f.key}:');
      for (final v in f.value.entries) {
        b.writeln('    ${v.key} = ${v.value} ${signals[v.key]?.unit ?? ''}');
      }
    }

    if (text.isNotEmpty) {
      b.writeln('\nStates');
      for (final e in text.entries) {
        final t = e.value;
        if (t.length == 1) {
          b.writeln('  ${e.key}: ${t.first.value}');
        } else {
          b.writeln('  ${e.key}:');
          for (final x in t.take(20)) {
            b.writeln('    ${formatClock(x.ms)}  ${x.value}');
          }
          if (t.length > 20) b.writeln('    ... ${t.length - 20} more changes');
        }
      }
    }

    if (numeric.isNotEmpty) {
      b.writeln('\nSignals');
      final rows = [
        [
          'signal',
          'unit',
          'n',
          'min',
          'mean',
          'max',
          'first',
          'last',
          'min at',
          'max at'
        ],
        for (final s in numeric.values)
          [
            s.key,
            signals[s.key]?.unit ?? '',
            '${s.count}',
            _num(s.min),
            _num(s.mean),
            _num(s.max),
            _num(s.first),
            _num(s.last),
            formatClock(s.minMs),
            formatClock(s.maxMs),
          ],
      ];
      final widths = [
        for (var c = 0; c < rows.first.length; c++)
          rows.map((r) => r[c].length).reduce((a, x) => a > x ? a : x),
      ];
      for (final r in rows) {
        b.writeln('  ${[
          for (var c = 0; c < r.length; c++)
            c < 2 ? r[c].padRight(widths[c]) : r[c].padLeft(widths[c]),
        ].join('  ').trimRight()}');
      }
    }

    if (trimsByCondition.isNotEmpty) {
      b.writeln('\nFuel trim by condition (mean %, positive adds fuel; '
          'total = short + long)');
      final banks = [
        for (final bank in const ['b1', 'b2'])
          if (trimsByCondition.values.any((m) =>
              m.containsKey('stft_$bank') || m.containsKey('ltft_$bank')))
            bank,
      ];
      for (final c in conditions) {
        final m = trimsByCondition[c];
        if (m == null) continue;
        final parts = <String>[];
        for (final bank in banks) {
          final st = m['stft_$bank'], lt = m['ltft_$bank'];
          String f(double? v) => v == null
              ? '    -'
              : '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}'.padLeft(5);
          final total = st == null || lt == null ? null : st.mean + lt.mean;
          parts.add('$bank short ${f(st?.mean)}  long ${f(lt?.mean)}  '
              'total ${f(total)}  (${st?.count ?? lt?.count ?? 0} samples)');
        }
        b.writeln('  ${c.padRight(11)} ${parts.join('   ')}');
      }
    }
    if (gpsFixes > 0) b.writeln('\nGPS: $gpsFixes position fixes recorded');
    if (notes.isNotEmpty) {
      b.writeln('\nNotes');
      for (final n in notes) {
        b.writeln('  ${formatClock(n.ms)}  ${n.text}');
      }
    }

    b.writeln('\nLink');
    b.writeln(
        '  $queries queries, mean reply ${meanReplyMs.toStringAsFixed(0)} ms'
        '${slowestTx == null ? '' : ', slowest $slowestMs ms ($slowestTx)'}');
    if (longestGapMs > 0) {
      b.writeln('  longest gap between good replies '
          '${(longestGapMs / 1000).toStringAsFixed(1)} s at ${formatClock(longestGapAtMs)}');
    }
    if (errors.isEmpty) {
      b.writeln('  no errors');
    } else {
      for (final e in errorsByCommand.entries) {
        b.writeln(
            '  ${e.key}: ${e.value.entries.map((x) => '${x.value} x ${x.key}').join(', ')}');
      }
    }

    if (events.isNotEmpty) {
      b.writeln('\nEvents');
      for (final e in events.take(60)) {
        b.writeln('  ${formatClock(e.ms)}  ${e.text}');
      }
      if (events.length > 60) b.writeln('  ... ${events.length - 60} more');
    }
    return b.toString();
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _stamp(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} '
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
String _list(Object? v) => v is List ? v.join(', ') : '$v';
String _num(double v) {
  if (v.isNaN || v.isInfinite) return '-';
  if (v == v.roundToDouble() && v.abs() < 1e9) return v.toStringAsFixed(0);
  return v.toStringAsFixed(v.abs() < 10 ? 3 : 1);
}

/// `m:ss.s` since the session started.
String formatClock(int ms) {
  final s = ms / 1000;
  final m = s ~/ 60;
  return '$m:${(s - m * 60).toStringAsFixed(1).padLeft(4, '0')}';
}
