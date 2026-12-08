import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';

/// A request's reply, parsed into per-ECU messages.
class ObdReply {
  const ObdReply(this.exchange, this.messages);
  final ElmExchange exchange;
  final List<ObdMessage> messages;

  ElmError? get error => exchange.reply.error;
  List<String> get lines => exchange.reply.lines;
}

/// Called for every command sent, successful or not.
typedef QueryHook = void Function({
  required String tx,
  required List<String> rx,
  required DateTime at,
  required Duration elapsed,
  String? error,
  Map<String, Object> values,
});

/// Talks ELM327: sets the adapter up, tracks its settings, and parses
/// replies accordingly.
class Elm327 {
  Elm327(this.channel, {this.onQuery});

  final ElmChannel channel;
  final QueryHook? onQuery;

  /// What `ATZ` or `ATI` reported, e.g. `ELM327 v1.5`.
  String? version;

  /// `AT@1`, when the adapter knows it.
  String? description;

  /// Whether the adapter prints headers (so replies name their ECU).
  bool headers = false;

  /// Known once the car has answered.
  ObdProtocol? protocol;

  /// Assume CAN until told otherwise: every car since 2008 is.
  bool get can => protocol?.isCan ?? true;

  /// Sends [command]. [decode] turns the parsed reply into values for the
  /// log. Adapter errors come back in the reply; a timeout or lost link
  /// throws [LinkException] after being reported to [onQuery].
  Future<ObdReply> query(
    String command, {
    Map<String, Object> Function(ObdReply reply)? decode,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final ElmExchange x;
    final sw = Stopwatch()..start();
    final at = DateTime.now();
    try {
      x = await channel.send(command, timeout: timeout);
    } on LinkException catch (e) {
      onQuery?.call(
        tx: command,
        rx: const [],
        at: at,
        elapsed: sw.elapsed,
        error: e.kind == LinkErrorKind.timeout ? 'timeout' : e.message,
      );
      rethrow;
    }
    final isAt = x.command.startsWith('AT');
    final reply = ObdReply(
        x,
        isAt
            ? const []
            : parseMessages(x.reply.lines, can: can, headers: headers));
    onQuery?.call(
      tx: x.command,
      rx: x.reply.lines,
      at: x.at,
      elapsed: x.elapsed,
      error: x.reply.error?.text,
      values: decode?.call(reply) ?? const {},
    );
    return reply;
  }

  /// Resets the adapter and puts it in the mode the parsers expect: no
  /// echo, no spaces, headers on, automatic protocol. Cheap clones reject
  /// some of these; only the reset and echo-off are essential.
  Future<void> setup() async {
    ObdReply r;
    try {
      r = await query('ATZ', timeout: const Duration(seconds: 6));
    } on LinkException catch (e) {
      if (e.kind != LinkErrorKind.timeout) rethrow;
      // Some adapters miss the first command after the link comes up.
      r = await query('ATZ', timeout: const Duration(seconds: 6));
    }
    version = _versionIn(r.lines);
    await query('ATE0');
    version ??= _versionIn((await query('ATI')).lines);
    await query('ATL0');
    await query('ATS0');
    headers = (await query('ATH1')).exchange.reply.isOk;
    await query('ATAT1');
    await query('ATSP0');
    final d = await query('AT@1');
    if (d.error == null && d.lines.isNotEmpty) description = d.lines.first;
  }

  static String? _versionIn(List<String> lines) {
    for (final l in lines) {
      if (l.toUpperCase().contains('ELM') || l.toUpperCase().contains('STN')) {
        return l;
      }
    }
    return lines.isEmpty ? null : lines.last;
  }

  /// Asks the car for its first support bitmap, which makes the adapter
  /// search for the bus. Returns the reply if the car answered, null if it
  /// stayed silent (ignition off). Sets [protocol] on success.
  Future<ObdReply?> wakeVehicle() async {
    // The search tries every protocol in turn; that can take ten seconds.
    final r = await query('0100', timeout: const Duration(seconds: 15));
    if (r.messages.isEmpty) return null;
    final dpn = await query('ATDPN');
    final p = ObdProtocol.parse(dpn.exchange.reply.text);
    if (p != null && p.number != 0 && p.isCan != can) {
      // Parsed with the wrong framing; the caller asks again.
      protocol = p;
      return query('0100');
    }
    protocol = p ?? protocol;
    return r;
  }

  /// Sends service 04, which erases the car's stored and pending codes,
  /// freeze frame and readiness monitors. Returns null if a module
  /// confirmed, otherwise why it did not happen. Only for a user who has
  /// just confirmed that this is what they want.
  Future<String?> clearCodes() async {
    final ElmExchange x;
    final sw = Stopwatch()..start();
    final at = DateTime.now();
    try {
      x = await channel.sendClearCodes();
    } on LinkException catch (e) {
      onQuery?.call(
        tx: clearCodesCommand,
        rx: const [],
        at: at,
        elapsed: sw.elapsed,
        error: e.kind == LinkErrorKind.timeout ? 'timeout' : e.message,
      );
      rethrow;
    }
    onQuery?.call(
      tx: x.command,
      rx: x.reply.lines,
      at: x.at,
      elapsed: x.elapsed,
      error: x.reply.error?.text,
    );
    return clearCodesFailure(
        parseMessages(x.reply.lines, can: can, headers: headers));
  }

  /// Battery voltage at the diagnostic connector, as the adapter measures
  /// it. Works with the ignition off.
  Future<double?> readVoltage() async {
    double? v;
    await query('ATRV', decode: (r) {
      v = r.error == null ? decodeAdapterVoltage(r.exchange.reply.text) : null;
      return v == null ? const {} : {adapterVoltage.key: v!};
    });
    return v;
  }
}
