import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'link.dart';

/// A link for tests: each command line written to it is answered by
/// [respond]. Return the reply text without the prompt, or null to stay
/// silent (a timeout from the channel's point of view).
class ScriptedLink extends BaseLink {
  ScriptedLink(this.respond);

  /// Answers from a fixed table; unknown commands get `?`.
  factory ScriptedLink.table(Map<String, String> replies) =>
      ScriptedLink((cmd) => replies[cmd] ?? '?');

  static const adapter = AdapterInfo(
      id: 'scripted', name: 'Scripted adapter', kind: LinkKind.demo);

  String? Function(String command) respond;

  /// Every command received, in order.
  final sent = <String>[];
  final _line = StringBuffer();

  @override
  Stream<AdapterInfo> discover(
          {Duration timeout = const Duration(seconds: 1)}) =>
      Stream.value(adapter);

  @override
  Future<void> open(AdapterInfo adapter) async => markOpen(adapter);

  @override
  Future<void> close() async => markClosed();

  /// Simulates the adapter being unplugged.
  void drop([String reason = 'link lost']) => reportDropped(reason);

  @override
  Future<void> write(Uint8List bytes) async {
    requireOpen();
    for (final b in bytes) {
      if (b != 0x0D) {
        _line.writeCharCode(b);
        continue;
      }
      final cmd = _line.toString();
      _line.clear();
      sent.add(cmd);
      final reply = respond(cmd);
      if (reply != null) {
        scheduleMicrotask(
            () => addInput(Uint8List.fromList(latin1.encode('$reply\r\r>'))));
      }
    }
  }
}
