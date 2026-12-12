import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('policy', () {
    test('normalizes and allows read-only requests', () {
      expect(checkCommand('01 0c'), '010C');
      expect(checkCommand('at sp 0'), 'ATSP0');
      expect(checkCommand('ATRV'), 'ATRV');
      for (final c in ['03', '07', '0A', '0902', '020C00', '0100']) {
        expect(checkCommand(c), c);
      }
    });

    test('refuses anything that changes the car', () {
      // clear codes, actuator test, UDS session / reset / write / routine
      for (final c in [
        '04',
        '0801',
        '1003',
        '1101',
        '14FFFFFF',
        '2EF190',
        '3101'
      ]) {
        expect(() => checkCommand(c), throwsA(isA<CommandPolicyError>()),
            reason: c);
      }
    });

    test('refuses AT commands that write the adapter', () {
      for (final c in [
        'ATPP0CSV23',
        'ATSD55',
        'AT@3ABCDEFGHIJKL',
        'ATBRD23',
        'ATMA',
        'STSBR9600'
      ]) {
        expect(() => checkCommand(c), throwsA(isA<CommandPolicyError>()),
            reason: c);
      }
    });

    test('refuses garbage', () {
      for (final c in ['', 'hello', '010', '0100000000000000']) {
        expect(() => checkCommand(c), throwsA(isA<CommandPolicyError>()),
            reason: c);
      }
    });
  });

  group('ElmReply', () {
    test('drops echo, blank lines and nulls', () {
      final r = ElmReply.parse('ATZ\r\r\rELM327 v1.5\r\r', command: 'ATZ');
      expect(r.lines, ['ELM327 v1.5']);
      expect(r.error, isNull);
    });

    test('recognizes OK', () {
      expect(ElmReply.parse('OK\r\r').isOk, isTrue);
    });

    test('classifies errors', () {
      expect(ElmReply.parse('NO DATA\r').error, ElmError.noData);
      expect(ElmReply.parse('?\r').error, ElmError.unknownCommand);
      expect(ElmReply.parse('SEARCHING...\rUNABLE TO CONNECT\r').error,
          ElmError.unableToConnect);
      expect(ElmReply.parse('CAN ERROR\r').error, ElmError.canError);
      expect(
          ElmReply.parse('BUS INIT: ...ERROR\r').error, ElmError.busInitError);
      expect(ElmReply.parse('BUS INIT: ERROR\r').error, ElmError.busInitError);
      expect(ElmReply.parse('ERR94\r').error, ElmError.internalError);
      expect(ElmReply.parse('STOPPED\r').error, ElmError.stopped);
    });

    test('keeps data that came before an error', () {
      final r = ElmReply.parse('7E8 04 41 0C 1A F8\r7E9 04 41 <DATA ERROR\r');
      expect(r.lines, ['7E8 04 41 0C 1A F8']);
      expect(r.error, ElmError.dataError);
    });

    test('skips search chatter', () {
      final r = ElmReply.parse('SEARCHING...\r7E8 06 41 00 BE 3F A8 13\r');
      expect(r.lines, ['7E8 06 41 00 BE 3F A8 13']);
      expect(ElmReply.parse('BUS INIT: OK\r41 00 BE 3F A8 13\r').lines,
          ['41 00 BE 3F A8 13']);
    });
  });

  group('ObdProtocol', () {
    test('parses ATDPN', () {
      final p = ObdProtocol.parse('A6')!;
      expect(p.number, 6);
      expect(p.automatic, isTrue);
      expect(p.isCan, isTrue);
      expect(ObdProtocol.parse('3')!.isCan, isFalse);
      expect(ObdProtocol.parse('3')!.name, 'ISO 9141-2');
      expect(ObdProtocol.parse('?'), isNull);
    });
  });

  group('parseMessages', () {
    test('CAN 11-bit single frames from two ECUs, padded or not', () {
      final m = parseMessages(['7E8 04 41 0C 1A F8', '7E90441 0C1AF0000000'],
          can: true, headers: true);
      expect(m.map((e) => e.ecu), ['7E8', '7E9']);
      expect(m[0].bytes, [0x41, 0x0C, 0x1A, 0xF8]);
      expect(m[1].bytes, [0x41, 0x0C, 0x1A, 0xF0]);
    });

    test('CAN 29-bit identifiers', () {
      final m =
          parseMessages(['18DAF110 03 41 0D 32'], can: true, headers: true);
      expect(m.single.ecu, '18DAF110');
      expect(m.single.bytes, [0x41, 0x0D, 0x32]);
    });

    test('CAN multi-frame reply is reassembled and trimmed', () {
      final m = parseMessages([
        '7E8 10 14 49 02 01 31 47 31',
        '7E8 21 4A 43 35 34 34 34 52',
        '7E8 22 37 32 35 32 33 36 37',
      ], can: true, headers: true);
      expect(m.single.bytes.length, 0x14);
      expect(decodeVin(m, can: true), '1G1JC5444R7252367');
    });

    test('interleaved multi-frame replies stay separate', () {
      final m = parseMessages([
        '7E8 10 08 43 03 01 01 01 02',
        '7E9 10 08 43 03 07 00 07 01',
        '7E8 21 01 03 AA AA AA AA AA',
        '7E9 21 07 02 00 00 00 00 00',
      ], can: true, headers: true);
      expect(decodeDtcs(m, DtcKind.stored, can: true), {
        '7E8': ['P0101', 'P0102', 'P0103'],
        '7E9': ['P0700', 'P0701', 'P0702'],
      });
    });

    test('older buses: three header bytes and a checksum', () {
      final m =
          parseMessages(['48 6B 10 41 0C 1A F8 C2'], can: false, headers: true);
      expect(m.single.ecu, '10');
      expect(m.single.bytes, [0x41, 0x0C, 0x1A, 0xF8]);
    });

    test('headers off, single and multi-frame', () {
      expect(
          parseMessages(['410C1AF8'], can: true, headers: false).single.bytes,
          [0x41, 0x0C, 0x1A, 0xF8]);
      final m = parseMessages([
        '014',
        '0: 49 02 01 31 47 31',
        '1: 4A 43 35 34 34 34 52',
        '2: 37 32 35 32 33 36 37'
      ], can: true, headers: false);
      expect(decodeVin(m, can: true), '1G1JC5444R7252367');
    });

    test('ignores lines that are not hex', () {
      expect(
          parseMessages(['garbage', '7E8 03 41 0D 00'],
              can: true, headers: true),
          hasLength(1));
    });
  });

  group('decoders', () {
    List<ObdMessage> can(String line) =>
        parseMessages([line], can: true, headers: true);

    Map<String, Object> pid(String line, int p) =>
        decodeLiveData(can(line), p).single.values;

    test('common PIDs', () {
      expect(pid('7E8 04 41 0C 1A F8', 0x0C), {'rpm': 1726.0});
      expect(pid('7E8 03 41 0D 64', 0x0D), {'speed_kmh': 100});
      expect(pid('7E8 03 41 05 7B', 0x05), {'coolant_c': 83});
      expect(pid('7E8 03 41 04 80', 0x04), {'load_pct': 50.2});
      expect(pid('7E8 03 41 06 80', 0x06), {'stft_b1': 0.0});
      expect(pid('7E8 03 41 07 90', 0x07), {'ltft_b1': 12.5});
      expect(pid('7E8 03 41 0E 8C', 0x0E), {'timing_deg': 6.0});
      expect(pid('7E8 04 41 10 01 F4', 0x10), {'maf_gs': 5.0});
      expect(pid('7E8 04 41 42 36 B0', 0x42), {'module_v': 14.0});
      expect(pid('7E8 04 41 14 5A 80', 0x14),
          {'o2_b1s1_v': 0.45, 'o2_b1s1_trim': 0.0});
      expect(pid('7E8 04 41 15 5A FF', 0x15), {'o2_b1s2_v': 0.45});
      expect(pid('7E8 06 41 34 80 00 80 00', 0x34),
          {'wb_b1s1_lambda': 1.0, 'wb_b1s1_ma': 0.0});
      expect(pid('7E8 04 41 44 80 00', 0x44), {'lambda_cmd': 1.0});
      expect(pid('7E8 04 41 03 02 00', 0x03), {'fuel_system_1': 'closed loop'});
      expect(pid('7E8 03 41 51 01', 0x51), {'fuel_type': 'gasoline'});
    });

    test('monitor status', () {
      // MIL on, 2 codes, spark; catalyst and evap supported, evap incomplete
      final v = pid('7E8 06 41 01 82 07 05 04', 0x01);
      expect(v['mil'], true);
      expect(v['dtc_count'], 2);
      expect(v['ignition_type'], 'spark');
      expect(v['monitors_incomplete'], 'evaporative system');
    });

    test('a short reply decodes to nothing rather than throwing', () {
      expect(pid('7E8 03 41 0C 1A', 0x0C), isEmpty);
    });

    test('replies to some other request are ignored', () {
      expect(decodeLiveData(can('7E8 03 41 0D 64'), 0x0C), isEmpty);
      expect(decodeLiveData(can('7E8 03 7F 01 12'), 0x0C), isEmpty);
    });

    test('unknown PID keeps its raw bytes', () {
      final d = decodeLiveData(can('7E8 03 41 A6 12'), 0xA6).single;
      expect(d.values, isEmpty);
      expect(d.data, [0x12]);
    });

    test('supported PID bitmap, merged across ECUs', () {
      final m = parseMessages(
          ['7E8 06 41 00 BE 3F A8 13', '7E9 06 41 00 80 00 00 00'],
          can: true, headers: true);
      final s = decodeSupportedPids(m, 0x00);
      expect(s, containsAll([0x01, 0x03, 0x04, 0x05, 0x0C, 0x0D, 0x1C, 0x20]));
      expect(s, isNot(contains(0x02)));
      expect(s, isNot(contains(0x0A)));
    });

    test('trouble codes on CAN and on older buses', () {
      expect(
          decodeDtcs(can('7E8 06 43 02 03 01 01 71'), DtcKind.stored,
              can: true),
          {
            '7E8': ['P0301', 'P0171']
          });
      expect(decodeDtcs(can('7E8 02 47 00'), DtcKind.pending, can: true),
          {'7E8': <String>[]});
      final old = parseMessages(['48 6B 10 43 01 33 C1 23 00 00 5A'],
          can: false, headers: true);
      expect(decodeDtcs(old, DtcKind.stored, can: false), {
        '10': ['P0133', 'U0123']
      });
    });

    test('code letters', () {
      expect(dtcFromBytes(0x01, 0x33), 'P0133');
      expect(dtcFromBytes(0x41, 0x23), 'C0123');
      expect(dtcFromBytes(0x9A, 0xBC), 'B1ABC');
      expect(dtcFromBytes(0xC1, 0x00), 'U0100');
    });

    test('freeze frame', () {
      final m = can('7E8 05 42 02 00 03 01');
      expect(decodeFreezeFrameDtc(m), 'P0301');
      expect(decodeFreezeFrameDtc(can('7E8 05 42 02 00 00 00')), isNull);
      expect(
          decodeLiveData(can('7E8 05 42 0C 00 1A F8'), 0x0C, service: 0x02)
              .single
              .values,
          {'rpm': 1726.0});
    });

    test('VIN on an older bus arrives four characters at a time', () {
      final m = parseMessages([
        '48 6B 10 49 02 01 00 00 00 31 00',
        '48 6B 10 49 02 02 47 31 4A 43 00',
        '48 6B 10 49 02 03 35 34 34 34 00',
        '48 6B 10 49 02 04 52 37 32 35 00',
        '48 6B 10 49 02 05 32 33 36 37 00',
      ], can: false, headers: true);
      expect(decodeVin(m, can: false), '1G1JC5444R7252367');
    });

    test('adapter voltage', () {
      expect(decodeAdapterVoltage('12.4V'), 12.4);
      expect(decodeAdapterVoltage('14.1'), 14.1);
      expect(decodeAdapterVoltage('?'), isNull);
    });
  });

  group('additions', () {
    test('policy: one identifier read, module addressing, never a clear', () {
      expect(checkCommand('22 11 01'), '221101');
      expect(checkCommand('at sh 7e0'), 'ATSH7E0');
      for (final c in [
        '22',
        '2211',
        '22110102',
        'ATSH18DAF110',
        'ATSH12345',
        'ATCP20',
        'ATSHZZZ'
      ]) {
        expect(() => checkCommand(c), throwsA(isA<CommandPolicyError>()),
            reason: c);
      }
      expect(() => checkCommand(clearCodesCommand),
          throwsA(isA<CommandPolicyError>()));
    });

    test('several PIDs in one reply', () {
      // rpm, speed, load in one multi-frame reply; the second ECU only
      // knows speed.
      final m = parseMessages([
        '7E8 10 08 41 0C 1A F8 0D 32',
        '7E8 21 04 80 00 00 00 00 00',
        '7E9 03 41 0D 31',
      ], can: true, headers: true);
      final d = decodeMultiLiveData(m, [0x0C, 0x0D, 0x04]);
      expect(d.keys, [0x0C, 0x0D, 0x04]);
      expect(d[0x0C]!.values, {'rpm': 1726.0});
      expect(d[0x0D]!.values, {'speed_kmh': 50});
      expect(d[0x0D]!.ecu, '7E8');
      expect(d[0x04]!.values, {'load_pct': 50.2});
      // A PID that was not asked for ends the parse; so does a short tail.
      expect(decodeMultiLiveData(m, [0x0C]).keys, [0x0C]);
      final cut =
          parseMessages(['7E8 04 41 0D 32 0C'], can: true, headers: true);
      expect(decodeMultiLiveData(cut, [0x0D, 0x0C]).keys, [0x0D]);
    });

    test('clear-codes replies', () {
      List<ObdMessage> can(String l) =>
          parseMessages([l], can: true, headers: true);
      expect(clearCodesFailure(can('7E8 01 44')), isNull);
      expect(clearCodesFailure(can('7E8 03 7F 04 22')),
          contains('conditions not correct'));
      expect(clearCodesFailure(const []), 'the car did not answer');
      // One module refusing does not matter if another cleared.
      expect(
          clearCodesFailure(parseMessages(['7E9 03 7F 04 22', '7E8 01 44'],
              can: true, headers: true)),
          isNull);
    });

    test('manufacturer-specific definitions', () {
      final defs = ExtendedPid.parseJson('''
        {"pids": [
          {"key": "trans_temp_c", "label": "Transmission temperature",
           "unit": "°C", "header": "7e1", "did": "1940", "add": -40},
          {"key": "boost_kpa", "did": "F40B", "offset": 1, "length": 2,
           "scale": 0.1, "signed": true}
        ]}''');
      expect(defs[0].request, '221940');
      expect(defs[0].source, '221940@7E1');
      expect(defs[0].decode([0x5A]), 50);
      expect(defs[1].header, isNull);
      expect(defs[1].decode([0x00, 0xFF, 0x9C]), -10.0);
      expect(defs[1].decode([0x00, 0x01]), isNull);
      final m = parseMessages(['7E9 04 62 19 40 5A', '7E8 03 7F 22 31'],
          can: true, headers: true);
      expect(decodeDataById(m, 0x1940), [0x5A]);
      expect(decodeDataById(m, 0x1941), isNull);
    });

    test('service 22 support bitmap, from a 2014 Forester FB25', () {
      // 62 10 A0 AC 04 DF D5
      final dids = decodeSupportedDids([0xAC, 0x04, 0xDF, 0xD5], 0x10A0);
      expect(dids.take(4), [0x10A1, 0x10A3, 0x10A5, 0x10A6]);
      expect(dids, containsAll([0x10B2, 0x10B4, 0x10B5, 0x10C0]));
      expect(dids, isNot(contains(0x10A2)));
      expect(decodeSupportedDids([0xAC], 0x10A0), isEmpty);
    });

    test('definition files are checked, with the entry named', () {
      for (final (text, why) in [
        ('nonsense', 'not valid JSON'),
        ('{"pids": 3}', 'expected'),
        ('[{"key": "Bad Key", "did": "1940"}]', 'entry 1'),
        ('[{"key": "rpm", "did": "1940"}]', 'already a standard signal'),
        ('[{"key": "aa", "did": "19"}]', 'four hex digits'),
        ('[{"key": "aa", "did": "1940", "header": "7E"}]', 'three hex'),
        ('[{"key": "aa", "did": "1940", "header": "98DAF110"}]', 'three hex'),
        ('[{"key": "aa", "did": "1940", "bit": 8}]', '"bit" must be 0 to 7'),
        ('[{"key": "aa", "did": "1940", "bit": 1, "mask": "02"}]', 'not both'),
        ('[{"key": "aa", "did": "1940", "mask": "1FF"}]', 'fits in 1 byte'),
        (
          '[{"key": "aa", "did": "1940", "values": {"on": "x"}}]',
          'whole numbers'
        ),
        ('[{"key": "aa", "did": "1940", "length": 9}]', '1 to 4'),
        ('[{"key":"aa","did":"1940"},{"key":"aa","did":"1941"}]', 'twice'),
      ]) {
        expect(
            () => ExtendedPid.parseJson(text),
            throwsA(isA<FormatException>()
                .having((e) => e.message, 'message', contains(why))),
            reason: text);
      }
    });
  });

  test('switches and modes decode to text', () {
    final defs = ExtendedPid.parseJson('''
      [{"key": "brake", "did": "1121", "header": "7E0", "bit": 3,
        "values": {"0": "off", "1": "on"}},
       {"key": "gear", "did": "1122", "mask": "F0",
        "values": {"1": "first", "2": "second"}},
       {"key": "low4", "did": "1123", "mask": "0F"}]''');
    expect(defs[0].value([0x08]), 'on');
    expect(defs[0].value([0xF7]), 'off');
    expect(defs[0].value([]), isNull);
    expect(defs[1].value([0x2F]), 'second');
    expect(defs[1].value([0x7F]), 'unknown (7)');
    // A mask without names stays a number.
    expect(defs[2].value([0xA5]), 5.0);
  });

  test('a module is addressed by an 11-bit or a 29-bit identifier', () {
    final defs = ExtendedPid.parseJson('''
      [{"key": "aa", "did": "1940", "header": "7e1"},
       {"key": "bb", "did": "1940", "header": "18da10f1"},
       {"key": "cc", "did": "1940"}]''');
    expect(defs[0].addressCommands, ['ATSH7E1']);
    expect(defs[0].extendedAddress, isFalse);
    expect(defs[1].addressCommands, ['ATCP18', 'ATSHDA10F1']);
    expect(defs[1].extendedAddress, isTrue);
    expect(defs[1].source, '221940@18DA10F1');
    expect(defs[2].addressCommands, isEmpty);
    // Everything these produce passes the policy, and so does the way back.
    for (final c in [
      ...defs[0].addressCommands,
      ...defs[1].addressCommands,
      ...ExtendedPid.restoreCommands(extendedAddress: true),
      ...ExtendedPid.restoreCommands(extendedAddress: false),
    ]) {
      expect(checkCommand(c), c);
    }
  });

  test('the engine controller wins whichever module answers first', () {
    // 2014 Subaru Forester, PID 01: the transmission (7E9) answers too,
    // with no monitors of its own, and sometimes gets in first. Both
    // orders, as logged.
    const engineFirst = ['7E80641010007E504', '7E906410100040000'];
    const transmissionFirst = ['7E906410100040000', '7E80641010007E504'];
    for (final rx in [engineFirst, transmissionFirst]) {
      final d =
          decodeLiveData(parseMessages(rx, can: true, headers: true), 0x01);
      expect(d.map((x) => x.ecu), ['7E8', '7E9'], reason: '$rx');
      expect(d.first.values['monitors_incomplete'], 'evaporative system');
      final multi = decodeMultiLiveData(
          parseMessages(rx, can: true, headers: true), [0x01]);
      expect(multi[0x01]!.ecu, '7E8');
    }
  });

  test('trouble codes are described', () {
    expect(describeDtc('P0172'), 'System too rich, bank 1');
    expect(describeDtc('p0302'), 'Cylinder 2 misfire');
    expect(describeDtc('P0128'), contains('thermostat'));
    expect(describeDtc('P0456'), contains('very small leak'));
    expect(describeDtc('P0700'), contains('transmission computer'));
    expect(describeDtc('P2A00'), contains('bank 1 sensor 1'));
    expect(describeDtc('U0101'), contains('transmission computer'));
    // No specific text: the family, and manufacturer codes say so.
    expect(dtcDescription('P1234'), isNull);
    expect(describeDtc('P1234'), 'Powertrain, manufacturer specific');
    expect(describeDtc('P0999'), 'Transmission');
    expect(describeDtc('C1201'), 'Chassis, manufacturer specific');
    expect(describeDtc('B0001'), 'Body');
    expect(describeDtc('nonsense'), isNull);
    // A maker's own codes, when the VIN says whose car it is.
    expect(
      describeDtc('P1443', vin: 'JF2SJAEC0EH000000'),
      'Evaporative vent control solenoid not working (Subaru)',
    );
    expect(describeDtc('p1160', vin: '4S4BRBCC0B3000000'), contains('spring'));
    expect(
      describeDtc('P1443', vin: '1HGCM82633A000000'),
      'Powertrain, manufacturer specific',
    );
    expect(describeDtc('P1234', vin: 'JF2SJAEC0EH000000'), contains('manufac'));
    expect(describeDtc('P0172', vin: 'JF2SJAEC0EH000000'), contains('rich'));
    expect(dtcDescriptionCount, greaterThan(500));
  });

  test("other makers' codes, and Subaru's brake and network ones", () {
    const forester = 'JF2SJAEC0EH000000';
    expect(
      describeDtc('C0071', vin: forester),
      'Steering angle sensor (Subaru)',
    );
    expect(describeDtc('C0023', vin: forester), contains('Front left'));
    expect(describeDtc('U1235', vin: forester), contains('EyeSight'));
    // A generic network code is the same on every make.
    expect(describeDtc('U0101', vin: forester), isNot(contains('Subaru')));
    // Not a Subaru: the same number is only its family.
    expect(describeDtc('C0071', vin: '1FTFW1E50NF000000'), 'Chassis');

    // One number, four meanings: the VIN decides.
    expect(
      describeDtc('P1121', vin: '1FTFW1E50NF000000'),
      'Throttle position sensor disagrees with the air flow sensor (Ford)',
    );
    expect(
      describeDtc('P1121', vin: '1G1ZT53826F000000'),
      'Throttle position sensor circuit intermittent, high (GM)',
    );
    expect(
      describeDtc('P1121', vin: '4T1BE46K07U000000'),
      'Accelerator pedal position sensor range or performance (Toyota)',
    );
    expect(
      describeDtc('P1121', vin: '1HGCM82633A000000'),
      'Throttle position lower than expected (Honda)',
    );
    expect(describeDtc('P1000', vin: '1FAHP3F20CL000000'), contains('not a'));
    expect(describeDtc('P1456', vin: '2HGFG12648H000000'), contains('tank'));
    expect(describeDtc('p1349', vin: 'JTDKB20U093000000'), contains('valve'));
    // A maker the app has no list for.
    expect(
      describeDtc('P1121', vin: 'WVWZZZ1KZ6W000000'),
      'Powertrain, manufacturer specific',
    );
  });

  test('signal keys are unique across the table', () {
    final keys = <String>{};
    final shared = <String>{};
    for (final p in knownPids) {
      for (final s in p.signals) {
        if (!keys.add(s.key)) shared.add(s.key);
      }
    }
    // Wideband lambda is the same quantity whichever PID form the car uses.
    expect(shared.every((k) => k.startsWith('wb_') && k.endsWith('_lambda')),
        isTrue,
        reason: '$shared');
  });
}
