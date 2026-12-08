/// `obd2`: work with session logs from the terminal, and record one from a
/// serial port or the simulated car.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:obd2_device/obd2_device.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_transport/obd2_transport.dart';

const _usage = '''
obd2 - Hangar 18 session logs from the terminal

  obd2 summarize <log> [--json]       digest: codes, signal ranges, errors
  obd2 csv <log> [--fill] [-o FILE]   decoded values as CSV
  obd2 redecode <log> [-o FILE]       regenerate values from the raw replies
  obd2 ports                          serial ports that might be an adapter
  obd2 log (--port DEV | --demo)      record a session
           [--baud N] [--out DIR] [--seconds N]

Logs are JSON Lines; see docs/log-format.md.
''';

Future<int> runCli(List<String> args,
    {StringSink? out, StringSink? err}) async {
  return _run(args, out ?? stdout, err ?? stderr);
}

Future<int> _run(List<String> args, StringSink out, StringSink err) async {
  final parser = ArgParser()
    ..addFlag('json', negatable: false)
    ..addFlag('fill', negatable: false)
    ..addFlag('demo', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addOption('output', abbr: 'o')
    ..addOption('port')
    ..addOption('baud', defaultsTo: '38400')
    ..addOption('out', defaultsTo: '.')
    ..addOption('seconds');
  final ArgResults a;
  try {
    a = parser.parse(args);
  } on FormatException catch (e) {
    err.writeln('${e.message}\n\n$_usage');
    return 64;
  }
  if (a.rest.isEmpty || a.flag('help')) {
    out.write(_usage);
    return a.flag('help') ? 0 : 64;
  }

  Future<SessionLog?> load() async {
    if (a.rest.length < 2) {
      err.writeln('which log file?');
      return null;
    }
    final f = File(a.rest[1]);
    if (!f.existsSync()) {
      err.writeln('no such file: ${f.path}');
      return null;
    }
    return SessionLog.read(f);
  }

  Future<void> emit(String text) async {
    final o = a.option('output');
    if (o == null) {
      out.write(text);
    } else {
      await File(o).writeAsString(text);
      out.writeln('wrote $o');
    }
  }

  switch (a.rest.first) {
    case 'summarize':
      final log = await load();
      if (log == null) return 66;
      final s = SessionSummary(log);
      await emit(a.flag('json')
          ? '${const JsonEncoder.withIndent('  ').convert(s.toJson())}\n'
          : s.toText());
      return 0;
    case 'csv':
      final log = await load();
      if (log == null) return 66;
      await emit(toCsv(log, fill: a.flag('fill')));
      return 0;
    case 'redecode':
      final log = await load();
      if (log == null) return 66;
      await emit(redecode(log).toText());
      return 0;
    case 'ports':
      final ports = SerialLink.candidatePorts();
      if (ports.isEmpty) {
        out.writeln('no candidate serial ports. Pair the adapter in the '
            "system's Bluetooth settings first.");
      }
      for (final p in ports) {
        out.writeln(
            looksLikeObdAdapter(p) ? '$p   <- looks like an adapter' : p);
      }
      return 0;
    case 'log':
      return _log(a, out, err);
  }
  err.writeln('unknown command "${a.rest.first}"\n\n$_usage');
  return 64;
}

Future<int> _log(ArgResults a, StringSink out, StringSink err) async {
  final port = a.option('port');
  if (port == null && !a.flag('demo')) {
    err.writeln('give --port DEV (see `obd2 ports`) or --demo');
    return 64;
  }
  final ObdLink link;
  final AdapterInfo adapter;
  if (port == null) {
    link = SimulatedLink();
    adapter = SimulatedLink.adapter;
  } else {
    link = SerialLink(baud: int.tryParse(a.option('baud')!) ?? 38400);
    adapter = AdapterInfo(id: port, name: port, kind: LinkKind.serial);
  }
  final controller = ObdController(link,
      appName: 'obd2_cli 0.1.0', platform: Platform.operatingSystem);
  final writer = await SessionLogWriter.create(Directory(a.option('out')!));
  out.writeln('recording to ${writer.file.path} (Ctrl-C to stop)');

  Phase? shown;
  final statusSub = controller.statusStream.listen((s) {
    if (s.phase == shown) return;
    shown = s.phase;
    out.writeln(switch (s.phase) {
      Phase.connecting => 'connecting to ${adapter.name}',
      Phase.settingUp => 'setting up the adapter',
      Phase.waitingForVehicle => 'waiting for the car (ignition on?)',
      Phase.reading => 'reading vehicle information',
      Phase.logging => 'logging: ${s.elmVersion}, ${s.protocol}, '
            'VIN ${s.vin ?? 'unknown'}, ${s.supportedPids.length} PIDs, '
            'codes ${[
          for (final d in s.dtcs.values) ...d
        ].join(' ').ifEmpty('none')}',
      Phase.disconnected => 'stopped: ${s.message}',
    });
  });
  final ticker = Timer.periodic(const Duration(seconds: 2), (_) {
    final v = controller.values;
    if (controller.status.phase != Phase.logging || v.isEmpty) return;
    String f(String k) => '${v[k]?.value ?? '-'}';
    out.writeln('  rpm ${f('rpm')}  speed ${f('speed_kmh')} km/h  '
        'coolant ${f('coolant_c')} C  battery ${f('adapter_v')} V  '
        '(${controller.status.queries} queries)');
  });

  try {
    await controller.connect(adapter, sink: writer);
  } on LinkException catch (e) {
    err.writeln(e.message);
    ticker.cancel();
    await statusSub.cancel();
    await controller.dispose();
    return 74;
  }
  final done = Completer<void>();
  final sigint = ProcessSignal.sigint.watch().listen((_) {
    if (!done.isCompleted) done.complete();
  });
  final seconds = int.tryParse(a.option('seconds') ?? '');
  final limit = seconds == null
      ? null
      : Timer(Duration(seconds: seconds), () {
          if (!done.isCompleted) done.complete();
        });
  final ended = controller.statusStream
      .firstWhere((s) => s.phase == Phase.disconnected)
      .then((_) {
    if (!done.isCompleted) done.complete();
  });
  await done.future;
  ended.ignore();
  limit?.cancel();
  ticker.cancel();
  await sigint.cancel();
  await controller.disconnect();
  await statusSub.cancel();
  await controller.dispose();
  out.writeln('${writer.count} records in ${writer.file.path}');
  return 0;
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
