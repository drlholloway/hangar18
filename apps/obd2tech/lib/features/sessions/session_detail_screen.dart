import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../app/format.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';
import '../../widgets/dtc_list.dart';
import '../../widgets/route_map.dart';
import '../../widgets/signal_picker.dart';
import '../../widgets/stacked_chart.dart';

class SessionDetailScreen extends ConsumerWidget {
  const SessionDetailScreen({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(sessionSummaryProvider(path));
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to sessions',
              onPressed: () => context.go('/sessions'),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text(
                p.basename(path),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Reload',
              onPressed: () => ref.invalidate(sessionSummaryProvider(path)),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: summary.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not read the log: $e')),
            data: (s) => _Body(path: path, s: s),
          ),
        ),
      ],
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.path, required this.s});
  final String path;
  final SessionSummary s;

  Future<void> _share(BuildContext context, String file) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file)],
        subject: p.basename(file),
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _exportCsv(BuildContext context) async {
    final log = await SessionLog.read(File(path));
    final out = File(path.replaceFirst(RegExp(r'\.obd\.jsonl$'), '.csv'));
    await out.writeAsString(toCsv(log, fill: true));
    if (!context.mounted) return;
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', out.path]);
    } else {
      await _share(context, out.path);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this session?'),
        content: Text('${p.basename(path)} will be removed for good.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await File(path).delete();
    ref.invalidate(sessionsProvider);
    if (context.mounted) context.go('/sessions');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final us = ref.watch(settingsProvider.select((x) => x.usUnits));
    final h = s.header;
    final recording =
        ref.watch(statusProvider).isConnected &&
        ref.read(connectionProvider).currentFile?.path == path;

    Widget section(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      ),
    );
    Widget fact(String label, String? value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: t.textTheme.bodyMedium?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: SelectableText(value ?? '-')),
        ],
      ),
    );
    String shown(String key, double v) =>
        showValue(key, v, us: us, unit: s.signals[key]?.unit).text;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => _share(context, path),
              icon: const Icon(Icons.ios_share),
              label: const Text('Share log'),
            ),
            if (Platform.isMacOS)
              OutlinedButton.icon(
                onPressed: () => Process.run('open', ['-R', path]),
                icon: const Icon(Icons.folder_open),
                label: const Text('Show in Finder'),
              ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: s.toText()));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Summary copied')),
                  );
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy summary'),
            ),
            OutlinedButton.icon(
              onPressed: () => _exportCsv(context),
              icon: const Icon(Icons.table_chart_outlined),
              label: const Text('Export CSV'),
            ),
            if (!recording)
              OutlinedButton.icon(
                onPressed: () => _delete(context, ref),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (s.numeric.isNotEmpty) section('Chart', [_SessionChart(path: path)]),
        if (s.gpsFixes > 1) _SessionMap(path: path),
        section('Session', [
          fact(
            'Started',
            h == null
                ? null
                : formatDateTime(
                    h.started.add(Duration(minutes: h.utcOffsetMinutes)),
                  ),
          ),
          fact('Length', formatDuration(s.duration)),
          if (s.info['car'] is String) fact('Car', s.info['car'] as String),
          fact('VIN', s.info['vin'] as String?),
          fact('Protocol', s.info['protocol'] as String?),
          fact(
            'Adapter',
            h == null
                ? null
                : '${h.adapterName}${s.info['elm_version'] != null ? ' (${s.info['elm_version']})' : ''}',
          ),
          fact(
            'Ended',
            recording
                ? 'still recording'
                : s.closedCleanly
                ? s.endReason
                : 'no end record (the app was closed mid-session)',
          ),
          fact(
            'Queries',
            '${s.queries}, mean reply ${s.meanReplyMs.toStringAsFixed(0)} ms'
                '${s.errors.isEmpty ? '' : ', ${s.errors.values.fold(0, (a, b) => a + b)} without an answer'}',
          ),
        ]),
        section('Trouble codes', [
          DtcList(
            vin: s.info['vin'] is String ? s.info['vin'] as String : null,
            codes: {for (final e in s.dtcs.entries) e.key: e.value.keys},
          ),
          for (final f in s.freezeFrames.entries)
            Text(
              'Freeze frame for ${f.key}: '
              '${f.value.entries.where((e) => e.value is num).take(6).map((e) {
                final x = showValue(e.key, e.value, us: us);
                return '${signalLabel(e.key)} ${x.text} ${x.unit}'.trim();
              }).join(', ')}',
              style: t.textTheme.bodySmall,
            ),
        ]),
        if (s.notes.isNotEmpty)
          section('Marks', [
            for (final n in s.notes) fact(formatClock(n.ms), n.text),
          ]),
        if (s.numeric.isNotEmpty)
          section('Signals', [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 20,
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 36,
                columns: const [
                  DataColumn(label: Text('Signal')),
                  DataColumn(label: Text('Min'), numeric: true),
                  DataColumn(label: Text('Mean'), numeric: true),
                  DataColumn(label: Text('Max'), numeric: true),
                  DataColumn(label: Text('Unit')),
                  DataColumn(label: Text('Samples'), numeric: true),
                ],
                rows: [
                  for (final x in s.numeric.values)
                    DataRow(
                      cells: [
                        DataCell(
                          Text(signalLabel(x.key, s.signals[x.key]?.label)),
                        ),
                        DataCell(Text(shown(x.key, x.min))),
                        DataCell(Text(shown(x.key, x.mean))),
                        DataCell(Text(shown(x.key, x.max))),
                        DataCell(
                          Text(
                            showValue(
                              x.key,
                              x.max,
                              us: us,
                              unit: s.signals[x.key]?.unit,
                            ).unit,
                          ),
                        ),
                        DataCell(Text('${x.count}')),
                      ],
                    ),
                ],
              ),
            ),
          ]),
        if (s.text.isNotEmpty)
          section('States', [
            for (final e in s.text.entries)
              fact(
                signalLabel(e.key, s.signals[e.key]?.label),
                e.value.length == 1
                    ? (e.value.first.value.isEmpty
                          ? 'none'
                          : e.value.first.value)
                    : e.value
                          .take(8)
                          .map((x) => '${formatClock(x.ms)} ${x.value}')
                          .join('\n'),
              ),
          ]),
        if (s.events.isNotEmpty)
          section('Events', [
            for (final e in s.events.take(40)) fact(formatClock(e.ms), e.text),
          ]),
        Text(path, style: t.textTheme.bodySmall),
      ],
    );
  }
}

/// The session's signals against time: choose which, and drag the range
/// slider to zoom in on a stretch of the drive.
class _SessionChart extends ConsumerStatefulWidget {
  const _SessionChart({required this.path});
  final String path;

  @override
  ConsumerState<_SessionChart> createState() => _SessionChartState();
}

class _SessionChartState extends ConsumerState<_SessionChart> {
  static const _defaults = ['rpm', 'speed_kmh', 'stft_b1', 'ltft_b1'];
  List<String>? _chosen;
  RangeValues? _range;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(sessionSeriesProvider(widget.path));
    final us = ref.watch(settingsProvider.select((x) => x.usUnits));
    return data.when(
      loading: () => const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text('Could not chart the log: $e'),
      data: (d) {
        final available = d.series.keys.toList();
        // Lanes of one or two signals, less whatever this log lacks.
        final chosen = [
          for (final lane in _chosen ?? _defaults)
            [
              for (final k in laneKeys(lane))
                if (d.series.containsKey(k)) k,
            ],
        ].where((lane) => lane.isNotEmpty).toList();
        final shown = chosen.isEmpty
            ? [
                for (final k in available.take(3)) [k],
              ]
            : chosen;
        final end = d.duration <= 0 ? 1.0 : d.duration;
        final range = _range ?? RangeValues(0, end);
        String label(String k) => signalLabel(k, d.signals[k]?.label);
        ChartSeries one(String k) {
          final unit = convertValue(k, 0, us: us, unit: d.signals[k]?.unit);
          final raw = d.series[k]!;
          return ChartSeries(
            label: label(k),
            unit: unit.unit,
            decimals: unit.decimals,
            t: raw.t,
            v: us
                ? [
                    for (final x in raw.v)
                      convertValue(
                        k,
                        x,
                        us: true,
                        unit: d.signals[k]?.unit,
                      ).value,
                  ]
                : raw.v,
          );
        }

        final lanes = [
          for (final lane in shown) [for (final k in lane) one(k)],
        ];
        final bands = [
          for (final k in bandKeys(d.states.keys))
            ChartBand(
              label: label(k),
              t: d.states[k]!.t,
              text: d.states[k]!.text,
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('session-signals'),
                  onPressed: () async {
                    final picked = await showSignalPicker(
                      context,
                      available: available,
                      selected: [for (final lane in shown) lane.join('+')],
                      label: label,
                    );
                    if (picked != null) setState(() => _chosen = picked);
                  },
                  icon: const Icon(Icons.tune),
                  label: const Text('Signals'),
                ),
                const Spacer(),
                if (_range != null)
                  TextButton(
                    key: const ValueKey('whole-session'),
                    onPressed: () => setState(() => _range = null),
                    child: const Text('Whole session'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: StackedChart.heightFor(lanes.length, bands: bands.length),
              child: StackedChart(
                key: const ValueKey('session-chart'),
                lanes: lanes,
                bands: bands,
                tMin: range.start,
                tMax: range.end,
                marks: d.marks,
                limitMax: end,
                onZoom: (a, b) => setState(
                  () => _range = a <= 0 && b >= end ? null : RangeValues(a, b),
                ),
              ),
            ),
            RangeSlider(
              values: range,
              min: 0,
              max: end,
              // Never let the window collapse to nothing.
              onChanged: (v) => setState(
                () => _range = v.end - v.start < end / 200 ? range : v,
              ),
            ),
            Text(
              'Touch the chart to read values at a moment. Pinch to zoom '
              'and slide two fingers to move along, or drag the slider '
              'ends.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }
}

/// The route of the drive, colored by a signal the user picks.
class _SessionMap extends ConsumerStatefulWidget {
  const _SessionMap({required this.path});
  final String path;

  @override
  ConsumerState<_SessionMap> createState() => _SessionMapState();
}

class _SessionMapState extends ConsumerState<_SessionMap> {
  static const _preferred = [
    'speed_kmh',
    'gps_speed_kmh',
    'rpm',
    'stft_b1',
    'load_pct',
  ];
  String? _key;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(sessionSeriesProvider(widget.path));
    final us = ref.watch(settingsProvider.select((x) => x.usUnits));
    final d = data.value;
    if (d == null || d.track.length < 2) return const SizedBox.shrink();
    final keys = d.series.keys.toList();
    final key =
        _key ??
        _preferred.firstWhere(
          d.series.containsKey,
          orElse: () => keys.isEmpty ? '' : keys.first,
        );
    final raw = d.series[key];
    final unit = d.signals[key]?.unit;
    final shown = convertValue(key, 0, us: us, unit: unit);
    // Each position takes the signal's latest value at that moment.
    final points = <RoutePoint>[];
    var i = -1;
    for (final g in d.track) {
      if (raw != null) {
        while (i + 1 < raw.t.length && raw.t[i + 1] <= g.t) {
          i++;
        }
      }
      points.add((
        lat: g.lat,
        lon: g.lon,
        value: raw == null || i < 0
            ? null
            : convertValue(key, raw.v[i], us: us, unit: unit).value,
      ));
    }
    String label(String k) => signalLabel(k, d.signals[k]?.label);
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Route', style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Color by'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButton<String>(
                      key: const ValueKey('map-signal'),
                      isExpanded: true,
                      value: keys.contains(key) ? key : null,
                      onChanged: (v) => setState(() => _key = v),
                      items: [
                        for (final k in keys)
                          DropdownMenuItem(
                            value: k,
                            child: Text(
                              label(k),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 320,
                child: RouteMap(
                  key: const ValueKey('route-map'),
                  points: points,
                  legend: '${label(key)} ${shown.unit}'.trim(),
                  format: (v) => v.toStringAsFixed(shown.decimals),
                ),
              ),
              Text(
                'The shape of the drive, north up: open circle at the start, '
                'filled at the end. No map is downloaded.',
                style: t.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
