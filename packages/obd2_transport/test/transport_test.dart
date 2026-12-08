import 'dart:async';

import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:test/test.dart';

void main() {
  group('ElmChannel', () {
    test('sends a command and returns the reply up to the prompt', () async {
      final link = ScriptedLink.table({'ATI': 'ELM327 v1.5'});
      await link.open(ScriptedLink.adapter);
      final ch = ElmChannel(link);
      final x = await ch.send('at i');
      expect(link.sent, ['ATI']);
      expect(x.reply.lines, ['ELM327 v1.5']);
    });

    test('never lets a forbidden command reach the link', () async {
      final link = ScriptedLink.table({});
      await link.open(ScriptedLink.adapter);
      final ch = ElmChannel(link);
      expect(() => ch.send('04'), throwsA(isA<CommandPolicyError>()));
      expect(() => ch.send('ATPP0CSV23'), throwsA(isA<CommandPolicyError>()));
      await Future<void>.delayed(Duration.zero);
      expect(link.sent, isEmpty);
    });

    test('serializes overlapping commands', () async {
      final link = ScriptedLink((c) => 'reply to $c');
      await link.open(ScriptedLink.adapter);
      final ch = ElmChannel(link);
      final r = await Future.wait([ch.send('010C'), ch.send('010D')]);
      expect(r.map((x) => x.reply.text), ['reply to 010C', 'reply to 010D']);
    });

    test('times out, reports it, and recovers', () async {
      var silent = true;
      final link = ScriptedLink((c) => silent ? null : '41 0C 00 00');
      await link.open(ScriptedLink.adapter);
      final ch = ElmChannel(link);
      final seen = <ElmExchange>[];
      ch.exchanges.listen(seen.add);
      await expectLater(
          ch.send('010C', timeout: const Duration(milliseconds: 30)),
          throwsA(isA<LinkException>()
              .having((e) => e.kind, 'kind', LinkErrorKind.timeout)));
      expect(seen.single.failure, isNotNull);
      silent = false;
      final x = await ch.send('010C');
      expect(x.reply.lines, ['41 0C 00 00']);
    });

    test('fails the pending command when the link drops', () async {
      final link = ScriptedLink((c) => null);
      await link.open(ScriptedLink.adapter);
      final ch = ElmChannel(link);
      final f = ch.send('010C');
      await Future<void>.delayed(Duration.zero);
      link.drop('unplugged');
      await expectLater(
          f,
          throwsA(isA<LinkException>()
              .having((e) => e.kind, 'kind', LinkErrorKind.disconnected)));
    });

    test('not connected', () async {
      final ch = ElmChannel(ScriptedLink.table({}));
      expect(() => ch.send('ATI'), throwsA(isA<LinkException>()));
    });
  });

  group('SimulatedLink', () {
    late SimulatedLink link;
    late ElmChannel ch;
    var t = Duration.zero;

    setUp(() async {
      t = const Duration(seconds: 100);
      link = SimulatedLink(latency: Duration.zero, clock: () => t);
      await link.open(SimulatedLink.adapter);
      ch = ElmChannel(link);
    });

    Future<List<ObdMessage>> ask(String cmd, {bool headers = true}) async =>
        parseMessages((await ch.send(cmd)).reply.lines,
            can: true, headers: headers);

    test('resets and identifies', () async {
      expect((await ch.send('ATZ')).reply.lines, ['ELM327 v1.5']);
      expect((await ch.send('ATE0')).reply.isOk, isTrue);
      expect(ObdProtocol.parse((await ch.send('ATDPN')).reply.text)!.isCan,
          isTrue);
    });

    test('answers from two ECUs with headers on', () async {
      await ch.send('ATE0');
      await ch.send('ATS0');
      await ch.send('ATH1');
      final m = await ask('010D');
      expect(m.map((e) => e.ecu), ['7E8', '7E9']);
      expect(decodeLiveData(m, 0x0D).first.values, contains('speed_kmh'));
      final s = decodeSupportedPids(await ask('0100'), 0);
      expect(s, containsAll([0x0C, 0x0D, 0x20]));
    });

    test('multi-frame VIN in both header modes', () async {
      await ch.send('ATE0');
      expect(decodeVin(await ask('0902', headers: false), can: true),
          SimulatedCar.vin);
      await ch.send('ATH1');
      expect(decodeVin(await ask('0902'), can: true), SimulatedCar.vin);
    });

    test('codes: stored from the start, pending after 45 s', () async {
      await ch.send('ATE0');
      await ch.send('ATH1');
      expect(decodeDtcs(await ask('03'), DtcKind.stored, can: true)['7E8'],
          ['P0171']);
      expect(decodeDtcs(await ask('07'), DtcKind.pending, can: true)['7E8'],
          ['P0301']);
      t = const Duration(seconds: 10);
      expect(decodeDtcs(await ask('07'), DtcKind.pending, can: true)['7E8'],
          isEmpty);
    });

    test('every supported engine PID decodes', () async {
      await ch.send('ATE0');
      await ch.send('ATH1');
      final supported = {
        ...decodeSupportedPids(await ask('0100'), 0x00),
        ...decodeSupportedPids(await ask('0120'), 0x20),
        ...decodeSupportedPids(await ask('0140'), 0x40),
      }.where((p) => !isSupportBitmapPid(p));
      expect(supported.length, greaterThan(20));
      for (final p in supported) {
        final d = decodeLiveData(await ask('01${hexByte(p)}'), p);
        expect(d, isNotEmpty, reason: hexByte(p));
        expect(d.first.values, isNotEmpty, reason: hexByte(p));
      }
    });

    test('several PIDs in one request', () async {
      await ch.send('ATE0');
      await ch.send('ATS0');
      await ch.send('ATH1');
      final d = decodeMultiLiveData(
          await ask('010C0D0411'), [0x0C, 0x0D, 0x04, 0x11]);
      expect(d.keys, [0x0C, 0x0D, 0x04, 0x11]);
      expect(d[0x0C]!.values['rpm'], isA<num>());
    });

    test('a module can be addressed for manufacturer data', () async {
      await ch.send('ATE0');
      await ch.send('ATH1');
      await ch.send('ATSH7E0');
      final data = decodeDataById(await ask('221101'), 0x1101)!;
      expect(SimulatedCar.demoExtended.decode(data), greaterThan(0));
      expect(decodeDataById(await ask('229999'), 0x9999), isNull);
      // Addressed to the transmission, the engine does not hear it.
      await ch.send('ATSH7E1');
      expect((await ch.send('221101')).reply.error, ElmError.noData);
      await ch.send('ATSH7DF');
      expect((await ask('010D')).length, 2);
    });

    test('clearing codes: only by the dedicated call, and it shows', () async {
      await ch.send('ATE0');
      await ch.send('ATH1');
      expect(() => ch.send('04'), throwsA(isA<CommandPolicyError>()));
      expect(decodeDtcs(await ask('03'), DtcKind.stored, can: true)['7E8'],
          ['P0171']);
      final x = await ch.sendClearCodes();
      expect(
          clearCodesFailure(
              parseMessages(x.reply.lines, can: true, headers: true)),
          isNull);
      expect(decodeDtcs(await ask('03'), DtcKind.stored, can: true)['7E8'],
          isEmpty);
      expect(decodeFreezeFrameDtc(await ask('020200')), isNull);
      expect(
          decodeLiveData(await ask('0101'), 0x01).first.values['mil'], false);
      // The fault is still there: it comes back as pending.
      t += const Duration(seconds: 25);
      expect(decodeDtcs(await ask('07'), DtcKind.pending, can: true)['7E8'],
          ['P0171']);
    });

    test('ignition off', () async {
      link.car.ignitionOn = false;
      final x = await ch.send('0100');
      expect(x.reply.error, ElmError.unableToConnect);
    });

    test('unsupported PID gives NO DATA', () async {
      expect((await ch.send('015C')).reply.error, ElmError.noData);
    });
  });

  test('MultiLink merges discovery and routes by kind', () async {
    final sim = SimulatedLink(latency: Duration.zero);
    final multi = MultiLink({LinkKind.demo: sim});
    expect(await multi.discover().toList(), [SimulatedLink.adapter]);
    await multi.open(SimulatedLink.adapter);
    expect(multi.isOpen, isTrue);
    final ch = ElmChannel(multi);
    expect((await ch.send('ATI')).reply.lines, ['ELM327 v1.5']);
    final dropped = multi.dropped.first;
    sim.drop();
    expect(await dropped, contains('unplugged'));
    expect(multi.isOpen, isFalse);
    await expectLater(
        multi.open(const AdapterInfo(id: 'x', name: 'x', kind: LinkKind.ble)),
        throwsA(isA<LinkException>()));
  });

  test('adapter names', () {
    expect(looksLikeObdAdapter('OBDII'), isTrue);
    expect(looksLikeObdAdapter('Vgate iCar Pro'), isTrue);
    expect(looksLikeObdAdapter('AirPods'), isFalse);
  });
}
