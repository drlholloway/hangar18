import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd2_protocol/obd2_protocol.dart';

import 'link.dart';

/// One command and what came back.
class ElmExchange {
  const ElmExchange({
    required this.command,
    required this.raw,
    required this.reply,
    required this.at,
    required this.elapsed,
    this.failure,
  });

  final String command;

  /// Everything received up to the prompt, untouched.
  final String raw;
  final ElmReply reply;

  /// When the command was sent.
  final DateTime at;
  final Duration elapsed;

  /// Set when no complete reply arrived (timeout, link dropped).
  final String? failure;
}

/// Sends one command at a time over a link and collects the reply up to the
/// ELM327's `>` prompt. Every command passes the read-only policy first.
class ElmChannel {
  ElmChannel(this.link, {DateTime Function()? now})
      : _now = now ?? DateTime.now {
    _inputSub = link.input.listen(_onBytes);
    _dropSub = link.dropped.listen((reason) {
      final p = _pending;
      _pending = null;
      p?.completeError(LinkException(LinkErrorKind.disconnected, reason));
    });
  }

  final ObdLink link;
  final DateTime Function() _now;
  late final StreamSubscription<Uint8List> _inputSub;
  late final StreamSubscription<String> _dropSub;
  final _exchanges = StreamController<ElmExchange>.broadcast();
  final _buffer = StringBuffer();
  Completer<String>? _pending;
  Future<void> _chain = Future<void>.value();

  /// A reply never arrived; its tail may still turn up and must not be
  /// taken for the answer to the next command.
  bool _stale = false;

  /// Every exchange, including failed ones, for logs and the console.
  Stream<ElmExchange> get exchanges => _exchanges.stream;

  /// Sends [command] and waits for the prompt. Throws [CommandPolicyError]
  /// for anything not read-only and [LinkException] on timeout or a dropped
  /// link. Adapter-reported errors (`NO DATA`) are in the reply, not thrown.
  Future<ElmExchange> send(String command,
      {Duration timeout = const Duration(seconds: 5)}) {
    final cmd = checkCommand(command); // policy before anything is queued
    return _enqueue(cmd, timeout);
  }

  /// Sends service 04: erases stored and pending codes, the freeze frame
  /// and the readiness monitors. The one command that changes the car, kept
  /// out of [send] so it cannot be reached by accident; callers must have
  /// the user's explicit confirmation.
  Future<ElmExchange> sendClearCodes(
          {Duration timeout = const Duration(seconds: 10)}) =>
      _enqueue(clearCodesCommand, timeout);

  Future<ElmExchange> _enqueue(String cmd, Duration timeout) {
    final done = Completer<ElmExchange>();
    _chain = _chain.then((_) async {
      try {
        done.complete(await _send(cmd, timeout));
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<ElmExchange> _send(String cmd, Duration timeout) async {
    if (!link.isOpen) {
      throw LinkException(LinkErrorKind.notOpen, 'not connected');
    }
    if (_stale) {
      // Give the late reply a moment to finish, then discard it.
      await _awaitPrompt(const Duration(seconds: 2)).catchError((_) => '');
      _stale = false;
    }
    _buffer.clear();
    final at = _now();
    final sw = Stopwatch()..start();
    final wait = _awaitPrompt(timeout);
    try {
      await link.write(Uint8List.fromList(ascii.encode('$cmd\r')));
      final raw = await wait;
      final x = ElmExchange(
        command: cmd,
        raw: raw,
        reply: ElmReply.parse(raw, command: cmd),
        at: at,
        elapsed: sw.elapsed,
      );
      _emit(x);
      return x;
    } on LinkException catch (e) {
      wait.ignore();
      _pending = null;
      if (e.kind == LinkErrorKind.timeout) _stale = true;
      final raw = _buffer.toString();
      _emit(ElmExchange(
        command: cmd,
        raw: raw,
        reply: ElmReply.parse(raw, command: cmd),
        at: at,
        elapsed: sw.elapsed,
        failure: e.message,
      ));
      rethrow;
    }
  }

  Future<String> _awaitPrompt(Duration timeout) {
    final c = _pending = Completer<String>();
    return c.future.timeout(timeout, onTimeout: () {
      if (identical(_pending, c)) _pending = null;
      throw LinkException(LinkErrorKind.timeout,
          'no reply within ${timeout.inMilliseconds} ms');
    });
  }

  void _onBytes(Uint8List bytes) {
    for (final b in bytes) {
      if (b == 0x3E) {
        // '>' - the adapter is ready for the next command
        final text = _buffer.toString();
        _buffer.clear();
        final p = _pending;
        _pending = null;
        p?.complete(text);
      } else if (b != 0) {
        _buffer.writeCharCode(b);
      }
    }
  }

  void _emit(ElmExchange x) {
    if (!_exchanges.isClosed) _exchanges.add(x);
  }

  Future<void> dispose() async {
    // None of these are awaited: ending a session must not wait on stream
    // bookkeeping (and under a test's fake clock those futures only
    // complete on the real event loop).
    unawaited(_inputSub.cancel());
    unawaited(_dropSub.cancel());
    unawaited(_exchanges.close());
  }
}
