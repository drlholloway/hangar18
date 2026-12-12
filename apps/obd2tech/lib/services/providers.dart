import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:obd2_device/obd2_device.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../platform/android_classic_link.dart';
import '../app/format.dart';
import '../platform/background_recording.dart';
import '../platform/gps.dart';
import '../platform/log_transfer.dart';
import '../platform/ble_link.dart';
import 'car_profiles.dart';
import 'settings.dart';

// ------------------------------------------------------------------ link

/// Every way this device can reach an adapter. Overridable for tests.
final linkProvider = Provider<ObdLink>((ref) {
  final demo = ref.watch(settingsProvider.select((s) => s.demoMode));
  final baud = ref.watch(settingsProvider.select((s) => s.serialBaud));
  final link = MultiLink({
    if (Platform.isAndroid || Platform.isMacOS || Platform.isIOS)
      LinkKind.ble: BleLink(),
    if (Platform.isAndroid) LinkKind.classic: AndroidClassicLink(),
    if (SerialLink.supported) LinkKind.serial: SerialLink(baud: baud),
    if (demo) LinkKind.demo: SimulatedLink(),
  });
  ref.onDispose(link.dispose);
  return link;
});

final appInfoProvider = FutureProvider<PackageInfo>(
  (ref) => PackageInfo.fromPlatform(),
);

/// Saved manufacturer definitions as a list. Text that no longer parses
/// counts as none: the editor reports it, and nothing is read meanwhile.
List<ExtendedPid> _parseExtended(String text) {
  if (text.trim().isEmpty) return const [];
  try {
    return ExtendedPid.parseJson(text);
  } on FormatException {
    return const [];
  }
}

/// The active car's manufacturer-specific definitions.
final extendedPidsProvider = Provider<List<ExtendedPid>>((ref) {
  final list = _parseExtended(
    ref.watch(settingsProvider.select((s) => s.extendedJson)),
  );
  extraSignals = {for (final x in list) x.key: x.signal};
  return list;
});

/// Puts one car's settings in place on the controller.
void _applyCar(ObdController c, Car car) {
  final extended = _parseExtended(car.extendedJson);
  extraSignals = {for (final x in extended) x.key: x.signal};
  c
    ..extendedPids = extended
    ..groupRequests = car.groupRequests
    ..scanExtended = car.scanExtended
    ..excludedPids = car.excludedPids
    ..fastOnly = car.fastOnly
    ..carName = car.name;
}

final controllerProvider = Provider<ObdController>((ref) {
  final version = ref.watch(appInfoProvider).value?.version;
  final c = ObdController(
    ref.watch(linkProvider),
    appName: 'obd2tech ${version ?? ''}'.trim(),
    platform: Platform.operatingSystem,
  );
  ref.listen(
    extendedPidsProvider,
    (_, x) => c.extendedPids = x,
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.groupRequests),
    (_, g) => c.groupRequests = g,
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.scanExtended),
    (_, v) => c.scanExtended = v,
    fireImmediately: true,
  );
  // The polling plan follows Settings, live.
  ref.listen(
    settingsProvider.select((s) => (s.excludedPids, s.fastOnly)),
    (_, plan) => c
      ..excludedPids = plan.$1
      ..fastOnly = plan.$2,
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.car.name),
    (_, name) => c.carName = name,
    fireImmediately: true,
  );
  // Once the car says which one it is, its entry in the garage takes over:
  // a saved car with that VIN becomes the active one, and a car that has
  // no VIN yet adopts it (not from the demo car, which is nobody's).
  c.onVin = (vin) async {
    final notifier = ref.read(settingsProvider.notifier);
    final s = ref.read(settingsProvider);
    final match = s.carWithVin(vin);
    if (match != null && match.id != s.activeCarId) {
      unawaited(notifier.selectCar(match.id));
    } else if (match == null &&
        s.car.vin.isEmpty &&
        c.status.adapter?.kind != LinkKind.demo) {
      unawaited(notifier.updateCar(s.car.copyWith(vin: vin)));
    }
    // A car the app knows gets its defaults the first time it is seen.
    final car = ref.read(settingsProvider).car;
    final profile = profileFor(
      ref.read(carProfilesProvider).value ?? const [],
      vin,
    );
    final updated = profile != null && car.vin == vin
        ? profile.applyTo(car)
        : car;
    if (!identical(updated, car)) {
      unawaited(notifier.updateCar(updated));
    }
    // The providers above catch up on their own; the session needs the
    // answer now, before it decides what to record.
    _applyCar(c, ref.read(settingsProvider).car);
  };
  ref.onDispose(c.dispose);
  return c;
});

final _statusStreamProvider = StreamProvider<ObdStatus>(
  (ref) => ref.watch(controllerProvider).statusStream,
);

/// Current connection status.
final statusProvider = Provider<ObdStatus>(
  (ref) =>
      ref.watch(_statusStreamProvider).value ??
      ref.watch(controllerProvider).status,
);

// ------------------------------------------------------------- live data

/// Time-stamped samples of one signal, oldest first.
class SignalHistory {
  /// Seconds since the session started.
  final List<double> t = [];
  final List<double> v = [];

  void add(double seconds, double value) {
    t.add(seconds);
    v.add(value);
    // About ten minutes at five samples a second; trimmed in chunks so it
    // is not a shuffle on every sample.
    if (t.length > 3600) {
      t.removeRange(0, 600);
      v.removeRange(0, 600);
    }
  }

  /// The most recent [n] values, for a sparkline.
  List<double> tail(int n) => v.length <= n ? v : v.sublist(v.length - n);
}

/// A text signal's changes: times in seconds, and the state from then on.
typedef StateHistory = ({List<double> t, List<String> text});

extension StateHistoryAdd on StateHistory {
  /// Records [state] at [seconds] if it differs from the current one.
  void add(double seconds, String state) {
    if (text.isNotEmpty && text.last == state) return;
    t.add(seconds);
    text.add(state);
  }
}

/// The text signals worth a strip on a chart: the fuel system's loop state
/// and any manufacturer-specific ones. At most three.
List<String> bandKeys(Iterable<String> keys) => [
  for (final k in keys)
    if (k == 'fuel_system_1' || !signalTable.containsKey(k)) k,
].take(3).toList();

/// Latest values and recent history per signal for the gauges and the live
/// chart. Rebuilds listeners at most a few times a second however fast
/// replies arrive.
class LiveData extends ChangeNotifier {
  LiveData(ObdController controller) {
    _sub = controller.valueStream.listen(_onValues);
    _noteSub = controller.notes.listen((n) {
      marks.add((t: n.ms / 1000, text: n.text));
      notifyListeners();
    });
    _statusSub = controller.statusStream.listen((s) {
      if (s.phase == Phase.connecting) {
        values.clear();
        history.clear();
        states.clear();
        marks.clear();
        latest = 0;
        notifyListeners();
      }
    });
  }

  final Map<String, LiveValue> values = {};
  final Map<String, SignalHistory> history = {};

  /// Text signals (open or closed loop, a switch): when each changed and
  /// what it became.
  final Map<String, StateHistory> states = {};

  /// The driver's marks this session.
  final List<({double t, String text})> marks = [];

  /// Time of the newest sample, in seconds since the session started.
  double latest = 0;
  late final StreamSubscription<Map<String, LiveValue>> _sub;
  late final StreamSubscription<NoteRecord> _noteSub;
  late final StreamSubscription<ObdStatus> _statusSub;
  Timer? _throttle;

  void _onValues(Map<String, LiveValue> changed) {
    values.addAll(changed);
    for (final e in changed.entries) {
      final n = e.value.number;
      final seconds = e.value.ms / 1000;
      final text = e.value.value;
      if (text is String) {
        states.putIfAbsent(e.key, () => (t: [], text: [])).add(seconds, text);
      }
      if (n == null) continue;
      if (seconds > latest) latest = seconds;
      history.putIfAbsent(e.key, SignalHistory.new).add(seconds, n);
    }
    _throttle ??= Timer(const Duration(milliseconds: 150), () {
      _throttle = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _throttle?.cancel();
    _sub.cancel();
    _noteSub.cancel();
    _statusSub.cancel();
    super.dispose();
  }
}

final liveDataProvider = ChangeNotifierProvider<LiveData>(
  (ref) => LiveData(ref.watch(controllerProvider)),
);

// --------------------------------------------------------------- sessions

/// Where session logs are kept. On macOS this is `~/Documents/Hangar18`,
/// somewhere Finder and other tools can reach; on Android the app's own
/// external files folder, visible over USB.
final sessionsDirProvider = FutureProvider<Directory>((ref) async {
  Directory? base;
  if (Platform.isAndroid) {
    base = await getExternalStorageDirectory();
    base = Directory(
      p.join(
        (base ?? await getApplicationDocumentsDirectory()).path,
        'sessions',
      ),
    );
  } else {
    base = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'Hangar18'),
    );
  }
  await base.create(recursive: true);
  return base;
});

class SessionFile {
  SessionFile(this.file, this.bytes, this.modified, {this.car, this.vin});
  final File file;
  final int bytes;
  final DateTime modified;

  /// The garage name the log was recorded under (logs since 0.2.0), and
  /// the VIN the car reported; null when the log has neither.
  final String? car;
  final String? vin;

  String get name => p.basename(file.path);

  /// Start time, from the file name.
  DateTime get started {
    final m = RegExp(r'obd_(\d{4})(\d\d)(\d\d)_(\d\d)(\d\d)(\d\d)')
        .firstMatch(name);
    if (m == null) return modified;
    final n = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    return DateTime(n[0], n[1], n[2], n[3], n[4], n[5]);
  }
}

/// Saved logs, newest first.
/// Which car a log is from: its `car` and `vin` info records, which are
/// written in the first seconds of a session, so only the head of the
/// file is read.
Future<(String?, String?)> _carOf(File f) async {
  try {
    final head = await f
        .openRead(0, 48 * 1024)
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    return sessionCar(head);
  } on FileSystemException {
    return (null, null);
  }
}

/// The `car` and `vin` info values in [text], the start of a session log.
(String?, String?) sessionCar(String text) {
  String? car, vin;
  for (final line in const LineSplitter().convert(text)) {
    if (!line.contains('"t":"info"')) continue;
    try {
      final r = jsonDecode(line);
      if (r is! Map || r['value'] is! String) continue;
      if (r['key'] == 'car') car = r['value'] as String;
      if (r['key'] == 'vin') vin = r['value'] as String;
    } on FormatException {
      // The last line of the head is usually cut short.
    }
    if (car != null && vin != null) break;
  }
  return (car, vin);
}

/// The car the sessions list is narrowed to, or null for all of them.
class SessionCarFilter extends Notifier<String?> {
  @override
  String? build() => null;
  void show(String? car) => state = car;
}

final sessionCarFilterProvider = NotifierProvider<SessionCarFilter, String?>(
  SessionCarFilter.new,
);

final sessionsProvider = FutureProvider<List<SessionFile>>((ref) async {
  final dir = await ref.watch(sessionsDirProvider.future);
  final out = <SessionFile>[];
  await for (final e in dir.list()) {
    if (e is File && e.path.endsWith(logFileSuffix)) {
      final st = await e.stat();
      final (car, vin) = await _carOf(e);
      out.add(SessionFile(e, st.size, st.modified, car: car, vin: vin));
    }
  }
  out.sort((a, b) => b.name.compareTo(a.name));
  return out;
});

/// A log's digest, computed off the UI thread (an hour of driving is tens
/// of thousands of lines).
final sessionSummaryProvider = FutureProvider.family<SessionSummary, String>((
  ref,
  path,
) async {
  final text = await File(path).readAsString();
  return Isolate.run(() => SessionSummary(SessionLog.parse(text)));
});

/// Every numeric signal of a saved session as time series, plus its marks.
class SessionSeries {
  SessionSeries(
    this.series,
    this.marks,
    this.duration,
    this.signals, {
    this.states = const {},
    this.track = const [],
  });
  final Map<String, ({List<double> t, List<double> v})> series;

  /// Text signals: when each changed and what it became.
  final Map<String, StateHistory> states;

  /// The route, when GPS was recorded.
  final List<({double t, double lat, double lon})> track;
  final List<({double t, String text})> marks;

  /// Seconds.
  final double duration;
  final Map<String, SignalInfo> signals;

  static SessionSeries of(SessionLog log) {
    final series = <String, ({List<double> t, List<double> v})>{};
    final states = <String, StateHistory>{};
    for (final q in log.samples) {
      for (final e in q.values.entries) {
        final v = e.value;
        if (v is String) {
          states
              .putIfAbsent(e.key, () => (t: [], text: []))
              .add(q.ms / 1000, v);
        }
        if (v is! num) continue;
        final s = series.putIfAbsent(e.key, () => (t: [], v: []));
        s.t.add(q.ms / 1000);
        s.v.add(v.toDouble());
      }
    }
    return SessionSeries(
      series,
      [for (final n in log.of<NoteRecord>()) (t: n.ms / 1000, text: n.text)],
      log.duration.inMilliseconds / 1000,
      log.signals,
      states: states,
      track: [
        for (final g in log.of<GpsRecord>())
          (t: g.ms / 1000, lat: g.lat, lon: g.lon),
      ],
    );
  }
}

final sessionSeriesProvider = FutureProvider.family<SessionSeries, String>((
  ref,
  path,
) async {
  final text = await File(path).readAsString();
  return Isolate.run(() => SessionSeries.of(SessionLog.parse(text)));
});

// ------------------------------------------------------------- connection

/// Opens the log for a new session: the sink and, when it is a file, where.
/// Overridable so tests can record to memory.
final logSinkFactoryProvider = Provider<Future<(LogSink, File?)> Function()>(
  (ref) => () async {
    final dir = await ref.read(sessionsDirProvider.future);
    final writer = await SessionLogWriter.create(dir);
    return (writer, writer.file);
  },
);

/// Starts and stops sessions: creates the log file, holds the screen on.
class ConnectionService {
  ConnectionService(this.ref);
  final Ref ref;

  /// The log being written, while connected.
  File? currentFile;
  StreamSubscription<ObdStatus>? _sub;
  StreamSubscription<GpsFix>? _gpsSub;

  Future<void> connect(AdapterInfo adapter) async {
    final controller = ref.read(controllerProvider);
    final (writer, file) = await ref.read(logSinkFactoryProvider)();
    currentFile = file;
    unawaited(_sub?.cancel());
    _sub = controller.statusStream.listen((s) {
      if (s.phase == Phase.disconnected) _ended();
    });
    // GPS only if the user turned it on and the permission is still there;
    // connecting never asks for it.
    final gps = ref.read(gpsSourceProvider);
    final withGps = ref.read(settingsProvider).recordGps && await gps.allowed();
    unawaited(
      backgroundRecording(true, location: withGps).then((failure) {
        if (failure != null) {
          controller.addEvent('background service did not start: $failure');
        }
      }),
    );
    unawaited(_gpsSub?.cancel());
    _gpsSub = withGps
        ? gps.fixes().listen(
            (f) => controller.addGps(
              lat: f.lat,
              lon: f.lon,
              altM: f.altM,
              speedKmh: f.speedKmh,
              accuracyM: f.accuracyM,
              heading: f.heading,
            ),
            onError: (Object _) {},
          )
        : null;
    if (ref.read(settingsProvider).keepAwake) {
      unawaited(WakelockPlus.enable().catchError((Object _) {}));
    }
    try {
      await controller.connect(adapter, sink: writer);
    } on LinkException {
      // Nothing was recorded; do not leave an empty file behind.
      final f = currentFile;
      _ended();
      try {
        await f?.delete();
      } catch (_) {}
      ref.invalidate(sessionsProvider);
    }
  }

  Future<void> disconnect() => ref.read(controllerProvider).disconnect();

  void _ended() {
    final finished = currentFile;
    if (finished != null && ref.read(settingsProvider).copyToDocuments) {
      // After the writer has had a moment to close the file.
      Future<void>.delayed(const Duration(seconds: 1), () async {
        if (await finished.exists()) await copyLogToDocuments(finished);
      });
    }
    currentFile = null;
    _sub?.cancel();
    _sub = null;
    _gpsSub?.cancel();
    _gpsSub = null;
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    unawaited(backgroundRecording(false));
    ref.invalidate(sessionsProvider);
  }
}

final connectionProvider = Provider<ConnectionService>(
  (ref) => ConnectionService(ref),
);

// ------------------------------------------------------------------- scan

class ScanState {
  const ScanState({
    this.adapters = const [],
    this.scanning = false,
    this.errors = const [],
    this.done = false,
  });
  final List<AdapterInfo> adapters;
  final bool scanning;
  final List<String> errors;

  /// At least one scan has finished.
  final bool done;
}

class ScanNotifier extends Notifier<ScanState> {
  StreamSubscription<AdapterInfo>? _sub;

  @override
  ScanState build() {
    ref.watch(linkProvider);
    ref.onDispose(() => _sub?.cancel());
    return const ScanState();
  }

  Future<void> scan() async {
    if (state.scanning) return;
    final link = ref.read(linkProvider);
    final found = <AdapterInfo>[];
    state = const ScanState(scanning: true);
    final finished = Completer<void>();
    void publish({bool scanning = true}) {
      // Likely adapters first, then strongest signal, then by name.
      final sorted = List.of(found)
        ..sort((a, b) {
          if (a.likelyObd != b.likelyObd) return a.likelyObd ? -1 : 1;
          if (a.kind != b.kind) return a.kind.index.compareTo(b.kind.index);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      state = ScanState(
        adapters: sorted,
        scanning: scanning,
        done: !scanning,
        errors: link is MultiLink
            ? link.discoveryErrors.values.toSet().toList()
            : const [],
      );
    }

    _sub = link.discover().listen(
      (a) {
        if (!found.contains(a)) found.add(a);
        publish();
      },
      onError: (Object _) {},
      onDone: finished.complete,
    );
    await finished.future;
    _sub = null;
    if (ref.mounted) publish(scanning: false);
  }
}

final scanProvider = NotifierProvider<ScanNotifier, ScanState>(
  ScanNotifier.new,
);
