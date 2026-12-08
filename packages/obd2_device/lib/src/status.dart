import 'package:meta/meta.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';

enum Phase {
  disconnected,

  /// Opening the link to the adapter.
  connecting,

  /// Resetting and configuring the adapter.
  settingUp,

  /// The adapter answers but the car does not: ignition off.
  waitingForVehicle,

  /// Reading what the car supports, its VIN and its trouble codes.
  reading,

  /// Polling live data.
  logging;

  bool get isConnected => index >= settingUp.index;
  bool get isBusy => this != disconnected;
}

/// The latest reading of one signal.
@immutable
class LiveValue {
  const LiveValue(this.value, this.ms);
  final Object value;

  /// Milliseconds since the session started.
  final int ms;

  double? get number => switch (value) {
        final num n => n.toDouble(),
        _ => null,
      };
}

/// Snapshot of the connection for the UI.
@immutable
class ObdStatus {
  const ObdStatus({
    this.phase = Phase.disconnected,
    this.adapter,
    this.message,
    this.elmVersion,
    this.protocol,
    this.vin,
    this.ecus = const [],
    this.supportedPids = const {},
    this.dtcs = const {},
    this.freezeDtc,
    this.started,
    this.queries = 0,
    this.failures = 0,
  });

  final Phase phase;
  final AdapterInfo? adapter;

  /// Why the last session ended, or what the current phase is waiting on.
  final String? message;
  final String? elmVersion;
  final ObdProtocol? protocol;
  final String? vin;
  final List<String> ecus;
  final Set<int> supportedPids;

  /// Codes by list, as last read. A missing key means "not read".
  final Map<DtcKind, Set<String>> dtcs;

  /// The code a stored freeze frame belongs to.
  final String? freezeDtc;
  final DateTime? started;
  final int queries;

  /// Queries that got an error or no reply.
  final int failures;

  bool get isConnected => phase.isConnected;

  ObdStatus copyWith({
    Phase? phase,
    AdapterInfo? adapter,
    String? Function()? message,
    String? elmVersion,
    ObdProtocol? protocol,
    String? vin,
    List<String>? ecus,
    Set<int>? supportedPids,
    Map<DtcKind, Set<String>>? dtcs,
    String? Function()? freezeDtc,
    DateTime? started,
    int? queries,
    int? failures,
  }) =>
      ObdStatus(
        phase: phase ?? this.phase,
        adapter: adapter ?? this.adapter,
        message: message != null ? message() : this.message,
        elmVersion: elmVersion ?? this.elmVersion,
        protocol: protocol ?? this.protocol,
        vin: vin ?? this.vin,
        ecus: ecus ?? this.ecus,
        supportedPids: supportedPids ?? this.supportedPids,
        dtcs: dtcs ?? this.dtcs,
        freezeDtc: freezeDtc != null ? freezeDtc() : this.freezeDtc,
        started: started ?? this.started,
        queries: queries ?? this.queries,
        failures: failures ?? this.failures,
      );
}
