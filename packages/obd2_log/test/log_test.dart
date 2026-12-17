import 'dart:io';

import 'package:obd2_log/obd2_log.dart';
import 'package:test/test.dart';

const text = '''
{"t":"header","format":1,"app":"t 1","platform":"android","started":"2026-12-07T02:00:00.000Z","utc_offset_min":-360,"adapter":{"name":"OBDII","id":"AA:BB","kind":"classic"}}
{"t":"info","ms":100,"key":"headers","value":true}
{"t":"info","ms":100,"key":"protocol_number","value":"6"}
{"t":"signals","ms":120,"defs":{"rpm":{"label":"Engine speed","unit":"rpm","src":"010C"},"coolant_c":{"label":"Coolant","unit":"°C","src":"0105"}}}
{"t":"dtc","ms":200,"kind":"stored","codes":{"7E8":["P0301"],"7E9":[]}}
{"t":"q","ms":1000,"tx":"010C","rx":["7E804410C1AF8"],"dur":40,"d":{"rpm":1726.0}}
{"t":"q","ms":1100,"tx":"0105","rx":["7E80341057B"],"dur":30,"d":{"coolant_c":83}}
{"t":"q","ms":1200,"tx":"015C","rx":[],"dur":210,"err":"NO DATA"}
{"t":"future","ms":1300,"anything":[1,2,3]}
{"t":"note","ms":1500,"text":"knock, \\"cold\\""}
{"t":"q","ms":9000,"tx":"010C","rx":["7E804410C0FA0"],"dur":35,"d":{"rpm":1000.0}}
{"t":"q","ms":9100,"tx":"0103","rx":["7E8044103 0200"],"dur":35,"d":{"fuel_system_1":"closed loop"}}
{"t":"dtc","ms":9500,"kind":"pending","codes":{"7E8":["P0171"]}}
{"t":"q","ms":9600,"tx":"010C","rx":["7E80441
''';

void main() {
  final log = SessionLog.parse(text);

  test('reads records, keeps unknown ones, skips a cut-off last line', () {
    expect(log.header!.adapterName, 'OBDII');
    expect(log.header!.started, DateTime.utc(2026, 12, 7, 2));
    expect(log.badLines, 1);
    expect(log.of<UnknownRecord>().single.json['anything'], [1, 2, 3]);
    expect(log.of<NoteRecord>().single.text, 'knock, "cold"');
    expect(log.signals['rpm']!.source, '010C');
    expect(log.info('headers'), true);
  });

  test('writing back what was read changes nothing', () {
    final again = SessionLog.parse(log.toText());
    expect(again.toText(), log.toText());
    expect(again.records.length, log.records.length);
  });

  test('a reply nobody can decode still ends a gap; the adapter does not', () {
    // The sweep's raw lines are from the Forester's log of 2026-12-17.
    final s = SessionSummary(SessionLog.parse('''
{"t":"q","ms":1000,"tx":"010C","rx":["7E804410C1AF8"],"dur":40,"d":{"rpm":1726.0}}
{"t":"q","ms":3000,"tx":"221001","rx":["7E8056210010400"],"dur":60}
{"t":"q","ms":5000,"tx":"221002","rx":["7E8056210020032"],"dur":60}
{"t":"q","ms":6000,"tx":"ATRV","rx":["13.8V"],"dur":30,"d":{"adapter_v":13.8}}
{"t":"q","ms":8500,"tx":"010C","rx":["7E804410C0FA0"],"dur":35,"d":{"rpm":1000.0}}
'''));
    expect(s.longestGapMs, 3500);
    expect(s.longestGapAtMs, 5000);
  });

  test('summary', () {
    final s = SessionSummary(log);
    expect(s.queries, 5);
    expect(s.numeric['rpm']!.count, 2);
    expect(s.numeric['rpm']!.min, 1000);
    expect(s.numeric['rpm']!.max, 1726);
    expect(s.numeric['rpm']!.maxMs, 1000);
    expect(s.numeric['rpm']!.mean, 1363);
    expect(s.text['fuel_system_1']!.single.value, 'closed loop');
    expect(s.dtcs['stored']!['P0301']!.ecu, '7E8');
    expect(s.dtcs['pending']!['P0171']!.ms, 9500);
    expect(s.errors, {'NO DATA': 1});
    expect(s.errorsByCommand['015C'], {'NO DATA': 1});
    expect(s.slowestTx, '015C');
    expect(s.longestGapMs, 7900);
    expect(s.closedCleanly, isFalse);
    final t = s.toText();
    expect(t, contains('2026-12-06 20:00:00 (UTC-06:00)'));
    expect(t, contains('P0301  stored'));
    expect(t, contains('without an end record'));
    expect(t, contains('1 unreadable line'));
    expect(t, contains('0:01.5  knock'));
    expect(s.toJson()['unreadable_lines'], 1);
  });

  test('csv, sparse and filled', () {
    final sparse = toCsv(log).trim().split('\n');
    expect(sparse.first, 'time_s,rpm (rpm),coolant_c (°C),fuel_system_1');
    expect(sparse[1], '1.000,1726.0,,');
    expect(sparse[2], '1.100,,83,');
    final filled = toCsv(log, fill: true).trim().split('\n');
    expect(filled[2], '1.100,1726.0,83,');
    expect(filled.last, '9.100,1000.0,83,closed loop');
  });

  test('redecode regenerates values from the raw reply', () {
    final wrong =
        SessionLog.parse(text.replaceAll('"rpm":1726.0', '"rpm":1.0'));
    final fixed = redecode(wrong);
    expect(fixed.of<QueryRecord>().first.values, {'rpm': 1726.0});
    // Requests that are not live data are left alone.
    expect(fixed.of<NoteRecord>().single.text, 'knock, "cold"');
  });

  test('file names sort by local start time', () {
    expect(logFileName(DateTime(2026, 12, 6, 9, 5, 7)),
        'obd_20261206_090507.obd.jsonl');
  });

  test('writer appends lines and flushes on close', () async {
    final dir = await Directory.systemTemp.createTemp('obd2log');
    addTearDown(() => dir.delete(recursive: true));
    final w = await SessionLogWriter.create(dir, started: DateTime(2026, 1, 2));
    for (final r in log.records) {
      w.add(r);
    }
    await w.close();
    w.add(const NoteRecord(1, 'after close')); // ignored
    expect(w.count, log.records.length);
    expect(w.file.path, endsWith('obd_20260102_000000.obd.jsonl'));
    expect(await w.file.readAsString(), log.toText());
  });

  test('fuel trims are split by what the engine was doing', () {
    var ms = 0;
    String q(String key, Object v) =>
        '{"t":"q","ms":${ms += 100},"tx":"01","rx":[],"dur":1,"d":{"$key":${v is String ? '"$v"' : v}}}';
    final lines = <String>[
      // Trims before engine speed is known are not classified.
      q('stft_b1', -30.0),
      // Cold, closed loop.
      q('rpm', 1500.0), q('coolant_c', 20), q('fuel_system_1', 'closed loop'),
      q('stft_b1', -2.0), q('ltft_b1', -4.0),
      // Warm idle: rich.
      q('coolant_c', 90), q('rpm', 700.0), q('speed_kmh', 0),
      q('load_pct', 22.0),
      q('stft_b1', -12.0), q('ltft_b1', -15.0), q('stft_b1', -14.0),
      // Cruise: fine.
      q('speed_kmh', 80), q('rpm', 1800.0), q('load_pct', 40.0),
      q('stft_b1', -1.0), q('ltft_b1', -3.0),
      // Full throttle goes open loop.
      q('load_pct', 95.0), q('fuel_system_1', 'open loop (load or decel)'),
      q('stft_b1', 0.0),
      // Back to closed loop, still loaded.
      q('fuel_system_1', 'closed loop'), q('stft_b1', 3.0),
    ];
    final s = SessionSummary(SessionLog.parse(lines.join('\n')));
    final t = s.trimsByCondition;
    expect(t.keys, unorderedEquals(SessionSummary.conditions));
    expect(t['warming up']!['stft_b1']!.mean, -2);
    expect(t['idle']!['stft_b1']!.mean, -13);
    expect(t['idle']!['stft_b1']!.count, 2);
    expect(t['idle']!['ltft_b1']!.mean, -15);
    expect(t['cruise']!['ltft_b1']!.mean, -3);
    expect(t['open loop']!['stft_b1']!.count, 1);
    expect(t['high load']!['stft_b1']!.mean, 3);
    final text = s.toText();
    expect(text, contains('Fuel trim by condition'));
    expect(
        text,
        contains(
            'idle        b1 short -13.0  long -15.0  total -28.0  (2 samples)'));
    expect(text, isNot(contains('b2')));
    expect((s.toJson()['fuel_trim_by_condition'] as Map)['idle'],
        containsPair('ltft_b1', containsPair('mean', -15.0)));
  });
}
