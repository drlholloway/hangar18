import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'records.dart';

/// Where a session's records go.
abstract class LogSink {
  void add(LogRecord record);
  Future<void> close();
}

/// Keeps records in memory; for tests.
class MemoryLogSink implements LogSink {
  final records = <LogRecord>[];
  bool closed = false;

  @override
  void add(LogRecord record) => records.add(record);
  @override
  Future<void> close() async => closed = true;

  Iterable<T> of<T extends LogRecord>() => records.whereType<T>();
}

/// `obd_20261206_193012.obd.jsonl` for a session started at [started]
/// (local time, so the files sort the way the driver remembers them).
String logFileName(DateTime started) {
  final t = started.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'obd_${t.year}${two(t.month)}${two(t.day)}'
      '_${two(t.hour)}${two(t.minute)}${two(t.second)}$logFileSuffix';
}

/// Appends records to a file, one JSON object per line. Flushes every
/// second so a crash or a dead battery loses at most that much.
class SessionLogWriter implements LogSink {
  SessionLogWriter._(this.file, this._out) {
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _flush());
  }

  /// Creates `<directory>/<logFileName(started)>`.
  static Future<SessionLogWriter> create(Directory directory,
      {DateTime? started}) async {
    await directory.create(recursive: true);
    final file =
        File(p.join(directory.path, logFileName(started ?? DateTime.now())));
    final raf = await file.open(mode: FileMode.writeOnlyAppend);
    return SessionLogWriter._(file, raf);
  }

  final File file;
  final RandomAccessFile _out;
  late final Timer _timer;
  final _pending = StringBuffer();
  Future<void> _writing = Future<void>.value();
  bool _closed = false;

  /// Records written so far.
  int count = 0;

  @override
  void add(LogRecord record) {
    if (_closed) return;
    _pending.writeln(jsonEncode(record.toJson()));
    count++;
  }

  void _flush() {
    if (_pending.isEmpty) return;
    final text = _pending.toString();
    _pending.clear();
    _writing = _writing.then((_) async {
      await _out.writeString(text);
      await _out.flush();
    }).catchError((Object _) {
      // Disk full or the file went away: keep the session running.
    });
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    _flush();
    await _writing;
    try {
      await _out.close();
    } catch (_) {}
  }
}
