import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_protocol/obd2_protocol.dart';

import '../../services/providers.dart';
import '../../services/settings.dart';

/// Which parameters the polling loop asks for. Fewer means each of the rest
/// is sampled more often, which matters with a slow adapter.
class SignalsScreen extends ConsumerWidget {
  const SignalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final set = ref.read(settingsProvider.notifier).set;
    final status = ref.watch(statusProvider);
    final supported = status.supportedPids;
    final t = Theme.of(context);
    // Once-only facts are read at the start of every session regardless.
    final pids = knownPids.where((p) => p.rate != PollRate.once).toList();
    if (supported.isNotEmpty) {
      // This car's parameters first.
      pids.sort((a, b) {
        final sa = supported.contains(a.pid), sb = supported.contains(b.pid);
        return sa == sb ? a.pid.compareTo(b.pid) : (sa ? -1 : 1);
      });
    }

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
              child: Text('Signals to record', style: t.textTheme.titleMedium),
            ),
            if (s.excludedPids.isNotEmpty)
              TextButton(
                onPressed: () => set(s.copyWith(excludedPids: const {})),
                child: const Text('All on'),
              ),
          ],
        ),
        const Divider(),
        Expanded(
          child: ListView(
            children: [
              SwitchListTile(
                title: const Text('Fast signals only'),
                subtitle: const Text(
                  'Skip temperatures, levels and long-term trims so engine '
                  'speed, throttle and the like are sampled more often.',
                ),
                value: s.fastOnly,
                onChanged: (v) => set(s.copyWith(fastOnly: v)),
              ),
              SwitchListTile(
                key: const ValueKey('group-requests'),
                title: const Text('Several values per request'),
                subtitle: const Text(
                  'Asks for up to six fast signals at once, for several '
                  'times the sample rate. On by default. CAN cars only, and '
                  'not every car or adapter allows it; if yours does not, '
                  'recording goes back to one at a time by itself and says '
                  'so in the log. Applies from the next session.',
                ),
                value: s.groupRequests,
                onChanged: (v) => set(s.copyWith(groupRequests: v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'Everything the car supports is still read once when a '
                  'session starts, whatever is switched off here. Changes '
                  'apply at once, even while recording.',
                  style: t.textTheme.bodySmall,
                ),
              ),
              for (final p in pids)
                CheckboxListTile(
                  dense: true,
                  value: !s.excludedPids.contains(p.pid),
                  title: Text(p.name),
                  subtitle: Text(
                    [
                      p.request,
                      p.rate.name,
                      if (supported.isNotEmpty && !supported.contains(p.pid))
                        'not on this car',
                    ].join(' · '),
                  ),
                  // A slow signal cannot be turned on while only fast ones
                  // are polled.
                  enabled: !(s.fastOnly && p.rate == PollRate.slow),
                  onChanged: (v) => set(
                    s.copyWith(
                      excludedPids: v == true
                          ? ({...s.excludedPids}..remove(p.pid))
                          : {...s.excludedPids, p.pid},
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
