import 'dart:convert';
import 'dart:io';

import 'package:obd2_cli/obd2_cli.dart';
import 'package:test/test.dart';

const fixture = 'test/fixtures/demo.obd.jsonl';

Future<(int, String, String)> run(List<String> args) async {
  final out = StringBuffer(), err = StringBuffer();
  final code = await runCli(args, out: out, err: err);
  return (code, out.toString(), err.toString());
}

void main() {
  test('summarize prints the digest', () async {
    final (code, out, _) = await run(['summarize', fixture]);
    expect(code, 0);
    expect(out, contains('VIN       1OBD2TECHDEM00001'));
    expect(out, contains('P0171  stored'));
    expect(out, contains('Freeze frame for P0171'));
    expect(out, contains(RegExp(r'rpm\s+rpm\s+\d+')));
    expect(out, contains('no errors'));
  });

  test('summarize --json is valid JSON with the same facts', () async {
    final (code, out, _) = await run(['summarize', fixture, '--json']);
    expect(code, 0);
    final j = jsonDecode(out) as Map<String, Object?>;
    expect((j['info'] as Map)['vin'], '1OBD2TECHDEM00001');
    expect((j['trouble_codes'] as Map)['stored'], contains('P0171'));
    final rpm = (j['signals'] as Map)['rpm'] as Map;
    // The freeze frame's 3375 rpm must not leak into the live statistics.
    expect(rpm['max'], lessThan(2000));
    expect(j['closed_cleanly'], true);
  });

  test('csv has a header row and a time column', () async {
    final (code, out, _) = await run(['csv', fixture, '--fill']);
    expect(code, 0);
    final lines = const LineSplitter().convert(out);
    expect(lines.first, startsWith('time_s,'));
    expect(lines.first, contains('rpm (rpm)'));
    expect(lines.length, greaterThan(20));
    expect(lines.last.split(',').length, lines.first.split(',').length);
  });

  test('redecode reproduces the recorded values', () async {
    final (code, out, _) = await run(['redecode', fixture]);
    expect(code, 0);
    expect(out, await File(fixture).readAsString());
  });

  test('usage and errors', () async {
    expect((await run([])).$1, 64);
    expect((await run(['summarize', 'nope.jsonl'])).$1, 66);
    expect((await run(['frobnicate'])).$1, 64);
    expect((await run(['log'])).$1, 64);
    expect((await run(['ports'])).$1, 0);
  });
}
