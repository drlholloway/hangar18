import 'dart:async';

import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';

import 'elm327.dart';
import 'status.dart';

/// Runs one logging session at a time: connect, set the adapter up, wait
/// for the car, read what it supports and its trouble codes, then poll live
/// data until disconnected. Everything sent and received goes to the
/// session's [LogSink].
class ObdController {
  ObdController(
    this.link, {
    this.appName = 'obd2tech',
    this.platform = 'unknown',
    this.dtcInterval = const Duration(seconds: 60),
    this.retryInterval = const Duration(seconds: 3),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _dropSub = link.dropped.listen((_) => _wake());
  }

  final ObdLink link;
  final String appName;
  final String platform;

  /// How often stored and pending codes are read again while logging, to
  /// catch one as it sets.
  final Duration dtcInterval;

  /// How often a silent car is asked again.
  final Duration retryInterval;
  final DateTime Function() _now;

  late final StreamSubscription<String> _dropSub;
  final _statusCtl = StreamController<ObdStatus>.broadcast();
  final _valuesCtl = StreamController<Map<String, LiveValue>>.broadcast();
  final _exchangeCtl = StreamController<QueryRecord>.broadcast();
  final _noteCtl = StreamController<NoteRecord>.broadcast();

  /// PIDs the polling loop skips. They are still read once at the start of
  /// a session, so the log shows what the car had to say. Takes effect on
  /// the next cycle.
  Set<int> excludedPids = const {};

  /// Poll only the fast signals (plus battery voltage now and then), for
  /// adapters that manage only a few replies a second.
  bool fastOnly = false;

  /// Ask for up to six fast PIDs in one request (CAN only). Several times
  /// the sample rate where the car allows it; where it does not, the loop
  /// notices and goes back to one at a time. Read when polling starts.
  bool groupRequests = false;

  /// Manufacturer-specific values to read as well. Read when a session's
  /// snapshot starts.
  List<ExtendedPid> extendedPids = const [];

  /// Once per session, ask the engine and transmission controllers which
  /// manufacturer identifiers they offer (the bitmap scheme Subaru uses,
  /// from 1000 up) and read each one once. The raw replies land in the
  /// log, so values nobody has a definition for yet can be worked out
  /// later. Done a few requests at a time between rounds of live data, so
  /// recording starts at once; live data is slower until it is through.
  bool scanExtended = false;

  /// How many scan requests go out between two rounds of live data.
  static const scanRequestsPerCycle = 3;
  _ExtendedScan? _scan;
  List<ExtendedPid> _extended = const [];

  /// Called once the car's VIN is known, before the list of what to record
  /// is settled, so the owner's settings for that car can be put in place
  /// ([extendedPids], [groupRequests], [excludedPids]...). Awaited.
  Future<void> Function(String vin)? onVin;

  /// What the user calls this car; written to the log as `car`.
  String? carName;

  /// The car uses 29-bit CAN identifiers.
  bool _extendedAddress = false;
  Completer<String?>? _clearRequest;
  bool _gpsAnnounced = false;

  ObdStatus _status = const ObdStatus();
  final Map<String, LiveValue> _values = {};
  LogSink? _sink;
  ElmChannel? _channel;
  Elm327? _elm;
  DateTime _started = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void>? _session;
  bool _stop = false;
  String? _stopReason;
  Completer<void>? _sleeper;
  bool _disposed = false;

  ObdStatus get status => _status;
  Stream<ObdStatus> get statusStream => _statusCtl.stream;

  /// Latest value of every signal seen this session.
  Map<String, LiveValue> get values => Map.unmodifiable(_values);

  /// The signals that just changed, as each reply is decoded.
  Stream<Map<String, LiveValue>> get valueStream => _valuesCtl.stream;

  /// Every command and reply as it is logged, for a console view.
  Stream<QueryRecord> get exchanges => _exchangeCtl.stream;

  /// Marks as they are added, for drawing on a live chart.
  Stream<NoteRecord> get notes => _noteCtl.stream;

  int get _ms => _now().difference(_started).inMilliseconds;

  void _set(ObdStatus s) {
    _status = s;
    if (!_statusCtl.isClosed) _statusCtl.add(s);
  }

  void _event(String text) => _sink?.add(EventRecord(_ms, text));
  void _info(String key, Object? value) =>
      _sink?.add(InfoRecord(_ms, key, value));

  /// Opens [adapter] and starts a session that records to [sink]. Returns
  /// once the link is open (or throws if it cannot be); the rest happens in
  /// the background and is reported through [statusStream].
  Future<void> connect(AdapterInfo adapter, {LogSink? sink}) async {
    if (_status.phase != Phase.disconnected) await disconnect();
    _stop = false;
    _stopReason = null;
    _gpsAnnounced = false;
    _values.clear();
    _set(ObdStatus(phase: Phase.connecting, adapter: adapter));
    try {
      await link.open(adapter);
    } catch (e) {
      await sink?.close();
      _set(ObdStatus(
          adapter: adapter,
          message: e is LinkException ? e.message : e.toString()));
      rethrow;
    }
    _started = _now();
    _sink = sink;
    sink?.add(HeaderRecord(
      app: appName,
      platform: platform,
      started: _started.toUtc(),
      utcOffsetMinutes: _started.timeZoneOffset.inMinutes,
      adapterName: adapter.name,
      adapterId: adapter.id,
      adapterKind: adapter.kind.name,
    ));
    final channel = _channel = ElmChannel(link, now: _now);
    _elm = Elm327(channel, onQuery: _onQuery);
    _set(_status.copyWith(phase: Phase.settingUp, started: _started));
    _session = _run();
  }

  /// Ends the session: finishes the command in flight, closes the log and
  /// the link.
  Future<void> disconnect([String reason = 'disconnected by user']) async {
    final s = _session;
    if (s == null) return;
    _stopReason ??= reason;
    _stop = true;
    _wake();
    await s;
  }

  /// Adds a marker to the log at the current moment.
  /// Records something the app noticed about itself (it went to the
  /// background, a service did not start) so a log explains its own gaps.
  /// Does nothing when no session is recording.
  void addEvent(String text) => _event(text);

  void addNote(String text) {
    final t = text.trim();
    if (t.isEmpty || _sink == null) return;
    final note = NoteRecord(_ms, t);
    _sink!.add(note);
    if (!_noteCtl.isClosed) _noteCtl.add(note);
  }

  /// Erases the car's stored and pending codes, freeze frame and readiness
  /// monitors (service 04), then reads the code lists again. The only
  /// thing this app does that changes the car: call it only after the user
  /// has confirmed. Completes with null on success, otherwise the reason
  /// nothing was cleared.
  Future<String?> clearCodes() {
    if (_status.phase != Phase.logging) {
      return Future.value('the car has to be connected and answering');
    }
    final c = _clearRequest ??= Completer<String?>();
    _wake();
    return c.future;
  }

  /// Done between two polling requests, never in the middle of a sequence.
  Future<void> _serviceClear(Elm327 elm) async {
    final c = _clearRequest;
    if (c == null) return;
    _clearRequest = null;
    _event("clearing codes at the user's request");
    final String? failure;
    try {
      failure = await elm.clearCodes();
    } catch (e) {
      c.complete('the adapter did not answer');
      rethrow;
    }
    if (failure != null) {
      _event('codes not cleared: $failure');
      c.complete(failure);
      return;
    }
    _event('codes cleared');
    try {
      for (final kind in DtcKind.values) {
        await _readDtcs(elm, kind);
      }
      _set(_status.copyWith(freezeDtc: () => null));
      await _readFreezeFrame(elm);
    } finally {
      c.complete(null);
    }
  }

  /// Records a position fix from the device's GPS. Ignored between
  /// sessions.
  void addGps({
    required double lat,
    required double lon,
    double? altM,
    double? speedKmh,
    double? accuracyM,
    double? heading,
  }) {
    if (_session == null || !_status.isConnected) return;
    final ms = _ms;
    final r = GpsRecord(ms,
        lat: lat,
        lon: lon,
        altM: altM,
        speedKmh: speedKmh,
        accuracyM: accuracyM,
        heading: heading);
    if (!_gpsAnnounced) {
      _gpsAnnounced = true;
      _sink?.add(SignalsRecord(ms, {
        for (final g in gpsSignals)
          g.key: SignalInfo(label: g.label, unit: g.unit, source: 'gps'),
      }));
    }
    _sink?.add(r);
    if (r.values.isEmpty) return;
    final changed = {
      for (final e in r.values.entries) e.key: LiveValue(e.value, ms),
    };
    _values.addAll(changed);
    if (!_valuesCtl.isClosed) _valuesCtl.add(changed);
  }

  void _onQuery({
    required String tx,
    required List<String> rx,
    required DateTime at,
    required Duration elapsed,
    String? error,
    Map<String, Object> values = const {},
  }) {
    final ms = at.difference(_started).inMilliseconds;
    final record = QueryRecord(ms,
        tx: tx,
        rx: rx,
        durMs: elapsed.inMilliseconds,
        error: error,
        values: values);
    _sink?.add(record);
    if (!_exchangeCtl.isClosed) _exchangeCtl.add(record);
    _status = _status.copyWith(
        queries: _status.queries + 1,
        failures: _status.failures + (error == null ? 0 : 1));
    if (values.isNotEmpty) {
      final changed = {
        for (final e in values.entries) e.key: LiveValue(e.value, ms),
      };
      _values.addAll(changed);
      if (!_valuesCtl.isClosed) _valuesCtl.add(changed);
    }
  }

  // ---------------------------------------------------------------- session

  Future<void> _run() async {
    final elm = _elm!;
    String? failure;
    try {
      await elm.setup();
      _info('elm_version', elm.version);
      if (elm.description != null) {
        _info('adapter_description', elm.description);
      }
      _info('headers', elm.headers);
      _set(_status.copyWith(elmVersion: elm.version));
      await elm.readVoltage();

      while (!_stop) {
        final first = await _waitForVehicle(elm);
        if (first == null) break; // stopped while waiting
        await _snapshot(elm, first);
        if (_stop) break;
        _set(_status.copyWith(phase: Phase.logging, message: () => null));
        _event('logging live data');
        await _poll(elm);
      }
    } on LinkException catch (e) {
      failure = e.kind == LinkErrorKind.timeout
          ? 'the adapter stopped answering'
          : e.message;
    } catch (e) {
      failure = 'internal error: $e';
    }
    await _finish(failure ?? _stopReason ?? 'disconnected');
  }

  Future<void> _finish(String reason) async {
    final pending = _clearRequest;
    _clearRequest = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete('the session ended first');
    }
    final sink = _sink;
    _sink = null;
    sink?.add(EndRecord(_ms, reason));
    await sink?.close();
    await _channel?.dispose();
    _channel = null;
    _elm = null;
    try {
      await link.close();
    } catch (_) {}
    _session = null;
    _set(ObdStatus(adapter: _status.adapter, message: reason));
  }

  /// Asks until the car answers. Returns the first support-bitmap reply, or
  /// null if the session was stopped meanwhile.
  Future<ObdReply?> _waitForVehicle(Elm327 elm) async {
    var announced = false;
    while (!_stop) {
      final r = await elm.wakeVehicle();
      if (r != null) return r;
      if (!announced) {
        announced = true;
        _event('the car is not answering (ignition off?)');
        _set(_status.copyWith(
            phase: Phase.waitingForVehicle,
            message: () => 'Waiting for the car. Is the ignition on?'));
      }
      await elm.readVoltage();
      await _sleep(retryInterval);
    }
    return null;
  }

  /// Reads the facts that do not change while driving and one sample of
  /// everything the car supports, known to the decoders or not.
  Future<void> _snapshot(Elm327 elm, ObdReply first) async {
    _set(_status.copyWith(
        phase: Phase.reading,
        protocol: elm.protocol,
        message: () => 'Reading vehicle information'));
    _info('protocol', elm.protocol?.name);
    _info('protocol_number',
        elm.protocol?.number.toRadixString(16).toUpperCase());

    final ecus = {for (final m in first.messages) m.ecu}.toList();
    final supported = decodeSupportedPids(first.messages, 0x00);
    for (var base = 0x20;
        base <= 0xC0 && supported.contains(base) && !_stop;
        base += 0x20) {
      final r = await elm.query('01${hexByte(base)}');
      supported.addAll(decodeSupportedPids(r.messages, base));
    }
    supported.removeWhere(isSupportBitmapPid);
    final sorted = supported.toList()..sort();
    _info('ecus', ecus);
    _info('supported_pids', [for (final p in sorted) hexByte(p)]);
    if (_stop) return;

    // The VIN comes before anything that depends on which car this is:
    // [onVin] may change what is recorded.
    final vin = decodeVin((await elm.query('0902')).messages, can: elm.can);
    if (vin != null) {
      _info('vin', vin);
      _set(_status.copyWith(vin: vin));
      await onVin?.call(vin);
    }
    final car = carName;
    if (car != null && car.isNotEmpty) _info('car', car);
    // Manufacturer data: a module can be addressed only on ISO 15765 CAN,
    // where the way back to the standard address is known, and only with
    // an identifier of the width the car uses.
    final p = elm.protocol?.number;
    final elevenBit = p == 6 || p == 8;
    _extendedAddress = p == 7 || p == 9;
    _extended = [
      for (final x in extendedPids)
        if (elm.can &&
            (x.header == null ||
                (x.extendedAddress ? _extendedAddress : elevenBit)))
          x,
    ];
    if (_extended.length != extendedPids.length) {
      _event('manufacturer data: skipped '
          '${extendedPids.length - _extended.length} addressed to a kind '
          'of CAN identifier this car does not use');
    }
    _sink?.add(SignalsRecord(_ms, {
      for (final x in _extended)
        x.key: SignalInfo(label: x.label, unit: x.unit, source: x.source),
      for (final p in sorted)
        if (pidTable[p] != null)
          for (final s in pidTable[p]!.signals)
            s.key: SignalInfo(
                label: s.label, unit: s.unit, source: pidTable[p]!.request),
      adapterVoltage.key: SignalInfo(
          label: adapterVoltage.label,
          unit: adapterVoltage.unit,
          source: 'ATRV'),
    }));
    _set(_status.copyWith(ecus: ecus, supportedPids: supported));
    if (_stop) return;

    for (final kind in DtcKind.values) {
      if (_stop) return;
      await _readDtcs(elm, kind);
    }
    if (_stop) return;
    await _readFreezeFrame(elm);

    for (final p in sorted) {
      if (_stop) return;
      await _readPid(elm, p);
    }
    for (final x in _extended) {
      if (_stop) return;
      await _readExtended(elm, x);
    }
    // The scan itself runs from the polling loop, so live data is not
    // held up by it.
    _scan = scanExtended && elevenBit ? _ExtendedScan(['7E0', '7E1']) : null;
  }

  /// The next few requests of the scan: one module's support bitmaps, then
  /// everything they list, each read once. Always ends back at the
  /// standard address. A lost reply leaves the scan where it was, to be
  /// asked again next time; [onTimeout] decides whether that is one too
  /// many.
  Future<void> _scanStep(Elm327 elm, void Function(LinkException) onTimeout,
      void Function() onReply) async {
    final scan = _scan;
    if (scan == null) return;
    final module = scan.modules.first;
    await elm.query('ATSH$module');
    try {
      for (var n = 0; n < scanRequestsPerCycle && !_stop; n++) {
        final found = scan.found;
        if (!scan.listed) {
          final base = scan.base;
          final r =
              await elm.query('22${hexByte(base >> 8)}${hexByte(base & 0xFF)}');
          onReply();
          final data = decodeDataById(r.messages, base);
          final more = data != null && data.length >= 4;
          if (more) found.addAll(decodeSupportedDids(data, base));
          scan.base += 0x20;
          if (more && data[3] & 1 == 1 && scan.base < 0x1800) continue;
          found.removeWhere((d) => d & 0x1F == 0); // the bitmaps themselves
          scan.listed = true;
          _info('extended_dids_$module', [
            for (final d in found)
              d.toRadixString(16).toUpperCase().padLeft(4, '0'),
          ]);
          if (found.isNotEmpty) {
            _event('manufacturer data: $module offers ${found.length} '
                'identifiers');
          }
        } else if (scan.next < found.length) {
          final d = found[scan.next];
          final x = _extended
              .where((x) => x.header == module && x.did == d)
              .firstOrNull;
          await elm.query('22${hexByte(d >> 8)}${hexByte(d & 0xFF)}',
              decode: (r) {
            final data = decodeDataById(r.messages, d);
            final v = data == null ? null : x?.value(data);
            return v == null ? const {} : {x!.key: v};
          });
          onReply();
          scan.next++;
        }
        if (scan.listed && scan.next >= found.length) {
          scan.nextModule();
          if (scan.modules.isEmpty) {
            _scan = null;
            _event('manufacturer data: scan finished');
          }
          break;
        }
      }
    } on LinkException catch (e) {
      onTimeout(e);
    } finally {
      // Unless the link has gone, in which case this throws as well and
      // the session ends either way.
      await elm.query('ATSH7DF');
    }
  }

  /// One manufacturer-specific read. Addresses the module if the
  /// definition names one, and always goes back to the standard address
  /// before anything else is sent. True if a value came back.
  Future<bool> _readExtended(Elm327 elm, ExtendedPid x) async {
    var answered = false;
    for (final c in x.addressCommands) {
      await elm.query(c);
    }
    await elm.query(x.request, decode: (r) {
      final data = decodeDataById(r.messages, x.did);
      final v = data == null ? null : x.value(data);
      answered = v != null;
      return v == null ? const {} : {x.key: v};
    });
    if (x.header != null) {
      for (final c
          in ExtendedPid.restoreCommands(extendedAddress: _extendedAddress)) {
        await elm.query(c);
      }
    }
    return answered;
  }

  Future<void> _readDtcs(Elm327 elm, DtcKind kind) async {
    final r = await elm.query(hexByte(kind.service));
    final byEcu = decodeDtcs(r.messages, kind, can: elm.can);
    if (byEcu.isEmpty) return; // list not supported, or the car went quiet
    final all = {for (final l in byEcu.values) ...l};
    final before = _status.dtcs[kind];
    if (before == null || !_sameSet(before, all)) {
      _sink?.add(DtcRecord(_ms, kind.name, byEcu));
      if (before != null) {
        final added = all.difference(before);
        if (added.isNotEmpty) {
          _event('new ${kind.name} code: ${added.join(', ')}');
        }
      }
    }
    _set(_status.copyWith(dtcs: {..._status.dtcs, kind: all}));
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  Future<void> _readFreezeFrame(Elm327 elm) async {
    final dtc = decodeFreezeFrameDtc((await elm.query('020200')).messages);
    if (dtc == null) return;
    final bitmap = await elm.query('020000');
    final pids = decodeSupportedPids(bitmap.messages, 0x00, service: 0x02)
        .where((p) => p != 0x02 && pidTable[p] != null)
        .toList()
      ..sort();
    final values = <String, Object>{};
    for (final p in pids) {
      if (_stop) return;
      // No decode here: these are old values, and must not be mistaken for
      // live samples. They go into the freeze record below.
      final r = await elm.query('02${hexByte(p)}00');
      final d = decodeLiveData(r.messages, p, service: 0x02);
      if (d.isNotEmpty) values.addAll(d.first.values);
    }
    _sink?.add(FreezeRecord(_ms, dtc, values));
    _set(_status.copyWith(freezeDtc: () => dtc));
  }

  /// One service 01 request. True if the car answered it.
  Future<bool> _readPid(Elm327 elm, int pid) async {
    var answered = false;
    await elm.query('01${hexByte(pid)}', decode: (r) {
      final d = decodeLiveData(r.messages, pid);
      answered = d.isNotEmpty;
      // The engine controller's comes first; take the first that decodes.
      for (final x in d) {
        if (x.values.isNotEmpty) return x.values;
      }
      return const {};
    });
    return answered;
  }

  /// The polling loop. Returns when stopped, or when the car goes quiet (the
  /// caller then waits for it to come back).
  Future<void> _poll(Elm327 elm) async {
    final known = _status.supportedPids.where(pidTable.containsKey).toList()
      ..sort();
    final fast = [
      for (final p in known)
        if (pidTable[p]!.rate == PollRate.fast) p,
    ];
    // -1 stands for the adapter's voltage reading; -2 and below for
    // manufacturer-specific values.
    final slow = [
      -1,
      for (final p in known)
        if (pidTable[p]!.rate == PollRate.slow) p,
      for (var i = 0; i < _extended.length; i++) -2 - i,
    ];
    final extended = _extended;
    var grouping = groupRequests && elm.can;
    var groupWorked = false;
    var groupFails = 0;
    final alone = <int>{};
    final groupMisses = <int, int>{};
    final misses = <int, int>{};
    var silentRun = 0;
    var timeouts = 0;
    var slowIndex = 0;
    var lastDtcRead = _now();

    Future<void> one(int pid) async {
      if (_stop) return;
      await _serviceClear(elm);
      if (pid == -1) {
        await elm.readVoltage();
        return;
      }
      bool ok;
      try {
        ok = pid < 0
            ? await _readExtended(elm, extended[-2 - pid])
            : await _readPid(elm, pid);
        timeouts = 0;
      } on LinkException catch (e) {
        // One lost reply is survivable; a run of them means the adapter
        // has gone.
        if (e.kind != LinkErrorKind.timeout || ++timeouts >= 3) rethrow;
        return;
      }
      if (ok) {
        silentRun = 0;
        misses.remove(pid);
        return;
      }
      if (pid < 0) {
        // A module that does not know an identifier says nothing about
        // whether the car is still there.
        final n = misses[pid] = (misses[pid] ?? 0) + 1;
        if (n >= 3) {
          slow.remove(pid);
          misses.remove(pid);
          _event('stopped asking for ${extended[-2 - pid].key}: '
              'no usable reply three times');
        }
        return;
      }
      silentRun++;
      final n = misses[pid] = (misses[pid] ?? 0) + 1;
      // Dropped only when the rest of the car is still talking: a PID the
      // bitmap promised but the ECU does not deliver.
      if (n >= 3 && silentRun < n) {
        fast.remove(pid);
        slow.remove(pid);
        misses.remove(pid);
        _event('stopped asking for PID ${hexByte(pid)}: no reply three times');
      }
    }

    /// Several PIDs in one request. What comes back missing is asked for
    /// alone from then on; if nothing ever comes back, grouping is off.
    Future<void> group(List<int> pids) async {
      if (_stop) return;
      await _serviceClear(elm);
      var got = const <int>{};
      try {
        await elm.query('01${pids.map(hexByte).join()}', decode: (r) {
          final d = decodeMultiLiveData(r.messages, pids);
          got = d.keys.toSet();
          return {for (final x in d.values) ...x.values};
        });
        timeouts = 0;
      } on LinkException catch (e) {
        if (e.kind != LinkErrorKind.timeout || ++timeouts >= 3) rethrow;
        return;
      }
      if (got.isEmpty) {
        if (groupWorked) {
          silentRun += pids.length;
        } else if (++groupFails >= 2) {
          grouping = false;
          _event('this car does not answer several PIDs in one request; '
              'asking one at a time');
        }
        return;
      }
      groupWorked = true;
      silentRun = 0;
      for (final p in pids) {
        if (got.contains(p)) {
          groupMisses.remove(p);
        } else if ((groupMisses[p] = (groupMisses[p] ?? 0) + 1) >= 3) {
          alone.add(p);
          groupMisses.remove(p);
          _event('PID ${hexByte(p)} is not answered in a group; '
              'asking for it alone');
        }
      }
    }

    var cycle = 0;
    if (grouping) _event('polling: several PIDs per request');
    String describePlan() => [
          if (fastOnly) 'fast signals only',
          if (excludedPids.isNotEmpty)
            'skipping ${(excludedPids.toList()..sort()).map(hexByte).join(' ')}',
        ].join(', ');
    var plan = describePlan();
    if (plan.isNotEmpty) _event('polling: $plan');

    while (!_stop) {
      final now = describePlan();
      if (now != plan) {
        plan = now;
        _event('polling: ${plan.isEmpty ? 'everything supported' : plan}');
      }
      await _serviceClear(elm);
      var asked = 0;
      final wanted = [
        for (final p in fast)
          if (!excludedPids.contains(p)) p,
      ];
      final together = grouping
          ? [
              for (final p in wanted)
                if (!alone.contains(p)) p,
            ]
          : const <int>[];
      if (together.length > 1) {
        for (var i = 0; i < together.length && grouping; i += 6) {
          final chunk = together.sublist(
              i, i + 6 > together.length ? together.length : i + 6);
          chunk.length == 1 ? await one(chunk.single) : await group(chunk);
          asked++;
        }
      }
      for (final p in wanted) {
        // Whatever the grouped requests did not cover.
        if (together.length > 1 && grouping && together.contains(p)) continue;
        await one(p);
        asked++;
      }
      if (fastOnly) {
        if (cycle % 10 == 0) {
          await one(-1);
          asked++;
        }
      } else {
        // The next slow item that is not excluded, if there is one.
        for (var i = 0; i < slow.length; i++) {
          final p = slow[slowIndex++ % slow.length];
          if (excludedPids.contains(p)) continue;
          await one(p);
          asked++;
          break;
        }
      }
      if (_scan != null && !_stop) {
        await _serviceClear(elm);
        await _scanStep(elm, (e) {
          if (e.kind != LinkErrorKind.timeout || ++timeouts >= 3) throw e;
        }, () => timeouts = 0);
        asked++;
      }
      cycle++;
      if (_stop) return;
      // Nothing left to ask: idle rather than spin.
      if (asked == 0) await _sleep(const Duration(milliseconds: 250));
      if (silentRun >= 6) {
        _event('the car stopped answering');
        return;
      }
      if (_now().difference(lastDtcRead) >= dtcInterval) {
        lastDtcRead = _now();
        await _readDtcs(elm, DtcKind.stored);
        await _readDtcs(elm, DtcKind.pending);
      }
      // Publish counters, and let timers and the UI run.
      _set(_status);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> _sleep(Duration d) async {
    if (_stop) return;
    final c = _sleeper = Completer<void>();
    final t = Timer(d, () {
      if (!c.isCompleted) c.complete();
    });
    await c.future;
    t.cancel();
    _sleeper = null;
  }

  void _wake() {
    final c = _sleeper;
    if (c != null && !c.isCompleted) c.complete();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await disconnect('app closed');
    unawaited(_dropSub.cancel());
    // Not awaited: a close only completes once every listener has been
    // told, and nothing here depends on that.
    unawaited(_statusCtl.close());
    unawaited(_valuesCtl.close());
    unawaited(_exchangeCtl.close());
    unawaited(_noteCtl.close());
  }
}

/// Where the scan of the modules' manufacturer identifiers has got to.
class _ExtendedScan {
  _ExtendedScan(this.modules);

  /// Modules still to do; the first is the one in hand.
  final List<String> modules;

  /// The next support bitmap to ask for, until [listed].
  int base = 0x1000;
  bool listed = false;
  final List<int> found = [];

  /// Index into [found] of the next identifier to read.
  int next = 0;

  void nextModule() {
    modules.removeAt(0);
    base = 0x1000;
    listed = false;
    found.clear();
    next = 0;
  }
}
