import 'package:obd2_protocol/obd2_protocol.dart';

import 'reader.dart';
import 'records.dart';

/// Decodes the raw reply lines of a live-data query again with the current
/// decoders. Returns null for records that are not service 01 requests.
Map<String, Object>? redecodeQuery(QueryRecord q,
    {required bool can, required bool headers}) {
  if (!q.tx.startsWith('01')) return null;
  if (q.tx.length > 4 && q.tx.length.isEven) {
    // Several PIDs asked for at once.
    final List<int> pids;
    try {
      pids = parseHex(q.tx.substring(2));
    } on FormatException {
      return null;
    }
    final parts = decodeMultiLiveData(
        parseMessages(q.rx, can: can, headers: headers), pids);
    return {for (final d in parts.values) ...d.values};
  }
  if (q.tx.length != 4) return null;
  final pid = int.tryParse(q.tx.substring(2), radix: 16);
  if (pid == null || isSupportBitmapPid(pid)) return null;
  final data =
      decodeLiveData(parseMessages(q.rx, can: can, headers: headers), pid);
  return data.isEmpty ? const {} : data.first.values;
}

/// A copy of [log] with every live-data record's values regenerated from
/// its raw reply. Use after a decoder fix: the raw lines are the record, the
/// values are a convenience.
SessionLog redecode(SessionLog log) {
  final headers = log.info('headers') != false;
  final protocol = ObdProtocol.parse('${log.info('protocol_number') ?? '6'}');
  final can = protocol?.isCan ?? true;
  return SessionLog([
    for (final r in log.records)
      if (r is QueryRecord)
        QueryRecord(r.ms,
            tx: r.tx,
            rx: r.rx,
            durMs: r.durMs,
            error: r.error,
            values: redecodeQuery(r, can: can, headers: headers) ?? r.values)
      else
        r,
  ], badLines: log.badLines);
}
