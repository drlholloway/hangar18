import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_log/obd2_log.dart';

import '../../services/providers.dart';

/// The raw conversation with the adapter, newest last. For working out why
/// an adapter misbehaves.
class ConsoleScreen extends ConsumerStatefulWidget {
  const ConsoleScreen({super.key});

  @override
  ConsumerState<ConsoleScreen> createState() => _ConsoleScreenState();
}

class _ConsoleScreenState extends ConsumerState<ConsoleScreen> {
  static const _max = 400;
  final _lines = <QueryRecord>[];
  StreamSubscription<QueryRecord>? _sub;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(controllerProvider).exchanges.listen((q) {
      if (_paused) return;
      setState(() {
        _lines.add(q);
        if (_lines.length > _max) _lines.removeRange(0, _lines.length - _max);
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final mono = t.textTheme.bodySmall?.copyWith(
      fontFamily: 'Menlo',
      fontFamilyFallback: const ['monospace'],
    );
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to settings',
              onPressed: () => context.go('/settings'),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text('Adapter console', style: t.textTheme.titleMedium),
            ),
            IconButton(
              tooltip: _paused ? 'Resume' : 'Pause',
              onPressed: () => setState(() => _paused = !_paused),
              icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
            ),
            IconButton(
              tooltip: 'Clear',
              onPressed: () => setState(_lines.clear),
              icon: const Icon(Icons.clear_all),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: _lines.isEmpty
              ? const Center(
                  child: Text(
                    'Commands and replies appear here while connected.',
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: _lines.length,
                  itemBuilder: (context, i) {
                    final q = _lines[_lines.length - 1 - i];
                    final reply = [
                      ...q.rx,
                      if (q.error != null) q.error!,
                    ].join(' | ');
                    return Text(
                      '${(q.ms / 1000).toStringAsFixed(2).padLeft(8)}  '
                      '${q.tx.padRight(7)} ${reply.isEmpty ? '(nothing)' : reply}'
                      '  ${q.durMs} ms',
                      style: q.error == null
                          ? mono
                          : mono?.copyWith(color: t.colorScheme.error),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
