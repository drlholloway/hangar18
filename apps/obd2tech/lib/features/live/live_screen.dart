import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_device/obd2_device.dart';

import '../../app/format.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';
import '../../widgets/signal_picker.dart';
import '../../widgets/sparkline.dart';
import '../../widgets/stacked_chart.dart';

/// Signals shown first, in this order; everything else follows.
const _priority = [
  'rpm', 'speed_kmh', 'coolant_c', 'load_pct', 'throttle_pct', 'map_kpa',
  'maf_gs', 'stft_b1', 'ltft_b1', 'stft_b2', 'ltft_b2', 'timing_deg',
  'o2_b1s1_v', 'wb_b1s1_lambda', 'intake_c', 'adapter_v', 'module_v',
  'fuel_level_pct', //
];

/// Totals and codes that are not worth a gauge.
const _hidden = {'dtc_count', 'obd_standard'};

/// Signals the chart starts with, when the car has them.
const _chartDefaults = ['rpm', 'speed_kmh', 'throttle_pct', 'stft_b1'];

/// Whether the Live tab shows the chart instead of the gauges.
class _ChartMode extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final liveChartModeProvider = NotifierProvider<_ChartMode, bool>(
  _ChartMode.new,
);

class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider);
    final live = ref.watch(liveDataProvider);
    final chart = ref.watch(liveChartModeProvider);
    final t = Theme.of(context);

    if (!status.isConnected && live.values.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.speed, size: 56, color: t.colorScheme.outline),
            const SizedBox(height: 12),
            const Text('Connect to an adapter to see live data.'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => context.go('/vehicle'),
              child: const Text('Choose an adapter'),
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.grid_view),
                    label: Text('Gauges'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.show_chart),
                    label: Text('Chart'),
                  ),
                ],
                selected: {chart},
                onSelectionChanged: (v) =>
                    ref.read(liveChartModeProvider.notifier).set(v.first),
              ),
            ),
            Expanded(child: chart ? const _LiveChart() : const _Gauges()),
          ],
        ),
        if (status.isConnected)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              key: const ValueKey('add-note'),
              onPressed: () => _addNote(context, ref),
              icon: const Icon(Icons.flag_outlined),
              label: const Text('Mark'),
            ),
          ),
      ],
    );
  }

  /// Marks the moment first, then asks what it was: the timestamp should be
  /// when the driver noticed, not when they finished typing.
  Future<void> _addNote(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(controllerProvider);
    final at = DateTime.now();
    final started = controller.status.started ?? at;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _NoteDialog(),
    );
    if (text == null) return;
    final ago = DateTime.now().difference(at).inSeconds;
    final stamp = formatDuration(at.difference(started));
    controller.addNote(ago >= 2 ? '$text (noticed at $stamp)' : text);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Marked "$text" at $stamp')));
    }
  }
}

int _rank(String k) {
  final i = _priority.indexOf(k);
  return i < 0 ? _priority.length : i;
}

class _Gauges extends ConsumerWidget {
  const _Gauges();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider);
    final live = ref.watch(liveDataProvider);
    final us = ref.watch(settingsProvider.select((s) => s.usUnits));
    final t = Theme.of(context);
    final numeric = <String>[], text = <String>[];
    for (final e in live.values.entries) {
      if (_hidden.contains(e.key)) continue;
      (e.value.value is num ? numeric : text).add(e.key);
    }
    numeric.sort((a, b) => _rank(a).compareTo(_rank(b)));

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisExtent: 112,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            delegate: SliverChildBuilderDelegate((context, i) {
              final k = numeric[i];
              return _Tile(
                key: ValueKey('tile-$k'),
                label: signalLabel(k),
                shown: showValue(k, live.values[k]!.value, us: us),
                history: live.history[k]?.tail(90) ?? const [],
                // Tapping a gauge puts that signal on the chart.
                onTap: () {
                  final s = ref.read(settingsProvider);
                  final current = s.chartSignals.isEmpty
                      ? [
                          for (final d in _chartDefaults)
                            if (live.history.containsKey(d)) d,
                        ]
                      : s.chartSignals;
                  if (!current.contains(k)) {
                    final next = [...current, k];
                    ref
                        .read(settingsProvider.notifier)
                        .set(
                          s.copyWith(
                            chartSignals: next.length > 6
                                ? next.sublist(next.length - 6)
                                : next,
                          ),
                        );
                  }
                  ref.read(liveChartModeProvider.notifier).set(true);
                },
              );
            }, childCount: numeric.length),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          sliver: SliverList.list(
            children: [
              for (final k in text)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          signalLabel(k),
                          style: t.textTheme.bodyMedium?.copyWith(
                            color: t.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(() {
                          final s = showValue(
                            k,
                            live.values[k]!.value,
                            us: us,
                          ).text;
                          return s.isEmpty ? 'none' : s;
                        }()),
                      ),
                    ],
                  ),
                ),
              if (status.phase != Phase.logging && status.isConnected)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Center(child: CircularProgressIndicator()),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The chosen signals against time, scrolling as samples arrive.
class _LiveChart extends ConsumerWidget {
  const _LiveChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(liveDataProvider);
    final settings = ref.watch(settingsProvider);
    final us = settings.usUnits;
    final available =
        live.history.keys.where((k) => !_hidden.contains(k)).toList()
          ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    // Lanes of one or two signals, less whatever this car does not send.
    final chosen = [
      for (final lane
          in settings.chartSignals.isEmpty
              ? _chartDefaults
              : settings.chartSignals)
        [
          for (final k in laneKeys(lane))
            if (live.history.containsKey(k)) k,
        ],
    ].where((lane) => lane.isNotEmpty).toList();
    final window = settings.chartWindow.toDouble();
    final tMax = live.latest;
    final tMin = tMax > window ? tMax - window : 0.0;

    final bands = [
      for (final k in bandKeys(live.states.keys))
        ChartBand(
          label: signalLabel(k),
          t: List.of(live.states[k]!.t),
          text: List.of(live.states[k]!.text),
        ),
    ];
    ChartSeries one(String k) => () {
      final h = live.history[k]!;
      final unit = convertValue(k, 0, us: us);
      return ChartSeries(
        label: signalLabel(k),
        unit: unit.unit,
        decimals: unit.decimals,
        // Copies, taken together: the history keeps growing while
        // this frame is painted.
        t: List.of(h.t),
        v: us
            ? [for (final x in h.v) convertValue(k, x, us: true).value]
            : List.of(h.v),
      );
    }();
    final series = [
      for (final lane in chosen) [for (final k in lane) one(k)],
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              OutlinedButton.icon(
                key: const ValueKey('chart-signals'),
                onPressed: available.isEmpty
                    ? null
                    : () async {
                        final picked = await showSignalPicker(
                          context,
                          available: available,
                          selected: [for (final lane in chosen) lane.join('+')],
                          label: signalLabel,
                        );
                        if (picked != null) {
                          await ref
                              .read(settingsProvider.notifier)
                              .set(settings.copyWith(chartSignals: picked));
                        }
                      },
                icon: const Icon(Icons.tune),
                label: const Text('Signals'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: DropdownButton<int>(
                      value: settings.chartWindow,
                      underline: const SizedBox.shrink(),
                      onChanged: (v) => ref
                          .read(settingsProvider.notifier)
                          .set(settings.copyWith(chartWindow: v ?? 120)),
                      items: const [
                        DropdownMenuItem(value: 30, child: Text('Last 30 s')),
                        DropdownMenuItem(value: 120, child: Text('Last 2 min')),
                        DropdownMenuItem(value: 300, child: Text('Last 5 min')),
                        DropdownMenuItem(
                          value: 600,
                          child: Text('Last 10 min'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: series.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Nothing to plot yet. Choose signals once the car is '
                      'answering.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    // Fill the screen; scroll only when lanes would be
                    // squeezed too thin to read.
                    final want = StackedChart.heightFor(
                      series.length,
                      bands: bands.length,
                    );
                    final chart = Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 84),
                      child: StackedChart(
                        key: const ValueKey('live-chart'),
                        lanes: series,
                        bands: bands,
                        tMin: tMin,
                        tMax: tMax,
                        marks: live.marks,
                      ),
                    );
                    return box.maxHeight >= want * 0.7 + 84
                        ? chart
                        : SingleChildScrollView(
                            child: SizedBox(height: want + 84, child: chart),
                          );
                  },
                ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.label,
    required this.shown,
    required this.history,
    this.onTap,
  });
  final String label;
  final Shown shown;
  final List<double> history;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.labelMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      shown.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.headlineSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(shown.unit, style: t.textTheme.labelMedium),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(child: Sparkline(values: history)),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();
  static const _quick = [
    'Stumble',
    'Noise',
    'Vibration',
    'Stall',
    'Warning light',
    'Marker',
  ];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('What happened?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final q in _quick)
              ActionChip(
                label: Text(q),
                onPressed: () => Navigator.pop(context, q),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          decoration: const InputDecoration(
            labelText: 'Or describe it',
            border: OutlineInputBorder(),
          ),
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (v) =>
              Navigator.pop(context, v.trim().isEmpty ? null : v.trim()),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          _text.text.trim().isEmpty ? null : _text.text.trim(),
        ),
        child: const Text('Save'),
      ),
    ],
  );
}
