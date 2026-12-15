import 'package:material_ui/material_ui.dart';

import 'stacked_chart.dart';

/// Lets the user choose which signals a chart shows, and which of them
/// share a lane. [selected] and the result are chart lanes: a signal key,
/// or two joined with `+`. Returns null if dismissed.
Future<List<String>?> showSignalPicker(
  BuildContext context, {
  required List<String> available,
  required List<String> selected,
  required String Function(String key) label,
  int max = 6,
}) => showModalBottomSheet<List<String>>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      _Picker(available: available, selected: selected, label: label, max: max),
);

class _Picker extends StatefulWidget {
  const _Picker({
    required this.available,
    required this.selected,
    required this.label,
    required this.max,
  });
  final List<String> available;
  final List<String> selected;
  final String Function(String key) label;
  final int max;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _chosen = <String>{};

  /// A signal drawn in another one's lane: guest -> host.
  final _over = <String, String>{};

  @override
  void initState() {
    super.initState();
    for (final lane in widget.selected) {
      final keys = laneKeys(lane).where(widget.available.contains).toList();
      _chosen.addAll(keys);
      if (keys.length > 1) _over[keys[1]] = keys[0];
    }
  }

  /// Signals that have a lane to themselves, so another can join them.
  List<String> _hostsFor(String key) => [
    for (final k in widget.available)
      if (k != key &&
          _chosen.contains(k) &&
          !_over.containsKey(k) &&
          !_over.entries.any((e) => e.value == k && e.key != key))
        k,
  ];

  void _toggle(String k, bool on) => setState(() {
    if (on) {
      _chosen.add(k);
    } else {
      _chosen.remove(k);
      _over.remove(k);
      _over.removeWhere((_, host) => host == k);
    }
  });

  List<String> _result() => [
    for (final k in widget.available)
      if (_chosen.contains(k) && !_over.containsKey(k))
        [
          k,
          for (final e in _over.entries)
            if (e.value == k) e.key,
        ].join('+'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final full = _chosen.length >= widget.max;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (context, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Signals on the chart (up to ${widget.max})',
                    style: t.textTheme.titleMedium,
                  ),
                ),
                FilledButton(
                  key: const ValueKey('picker-done'),
                  onPressed: () => Navigator.pop(context, _result()),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Use the layers button to draw a signal in the same lane as '
              'another, each on its own scale.',
              style: t.textTheme.bodySmall,
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              controller: scroll,
              children: [
                for (final k in widget.available)
                  CheckboxListTile(
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _chosen.contains(k),
                    title: Text(widget.label(k)),
                    subtitle: _over[k] == null
                        ? null
                        : Text('With ${widget.label(_over[k]!)}'),
                    secondary: !_chosen.contains(k)
                        ? null
                        : PopupMenuButton<String>(
                            key: ValueKey('overlay-$k'),
                            tooltip: 'Share a lane',
                            icon: Icon(
                              _over[k] == null
                                  ? Icons.layers_outlined
                                  : Icons.layers,
                            ),
                            onSelected: (host) => setState(
                              () => host.isEmpty
                                  ? _over.remove(k)
                                  : _over[k] = host,
                            ),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: '',
                                child: Text('Its own lane'),
                              ),
                              // A signal that already hosts another stays
                              // where it is.
                              if (!_over.containsValue(k))
                                for (final h in _hostsFor(k))
                                  PopupMenuItem(
                                    value: h,
                                    child: Text('With ${widget.label(h)}'),
                                  ),
                            ],
                          ),
                    // At the limit, only unchecking is possible.
                    onChanged: full && !_chosen.contains(k)
                        ? null
                        : (v) => _toggle(k, v == true),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
