import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_device/obd2_device.dart';
import 'package:obd2_protocol/obd2_protocol.dart';
import 'package:obd2_transport/obd2_transport.dart';
import 'package:path/path.dart' as p;

import '../../app/format.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';
import '../../widgets/dtc_list.dart';

class VehicleScreen extends ConsumerWidget {
  const VehicleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider);
    return status.phase == Phase.disconnected
        ? _AdapterPicker(lastMessage: status.message)
        : _Connected(status: status);
  }
}

class _AdapterPicker extends ConsumerStatefulWidget {
  const _AdapterPicker({this.lastMessage});
  final String? lastMessage;

  @override
  ConsumerState<_AdapterPicker> createState() => _AdapterPickerState();
}

class _AdapterPickerState extends ConsumerState<_AdapterPicker> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !ref.read(scanProvider).done) {
        ref.read(scanProvider.notifier).scan();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scan = ref.watch(scanProvider);
    final t = Theme.of(context);
    final hint = Platform.isAndroid
        ? 'Most ELM327 adapters use classic Bluetooth: pair yours in '
              "Android's Bluetooth settings first (the PIN is usually 1234 or "
              '0000) and it will be listed here. Bluetooth LE adapters need '
              'no pairing.'
        : 'Bluetooth LE adapters appear on their own. A classic Bluetooth '
              'adapter must be paired in System Settings first; it is then '
              'listed here as a serial port.';
    // Many adapters answer on both kinds of Bluetooth. Classic is the one
    // that has held a connection for a whole drive, so it goes first and
    // the other entry says so.
    final classicNames = {
      for (final a in scan.adapters)
        if (a.kind == LinkKind.classic) a.name.toLowerCase(),
    };
    bool fallback(AdapterInfo a) =>
        a.kind == LinkKind.ble && classicNames.contains(a.name.toLowerCase());
    final adapters = [
      ...scan.adapters.where((a) => !fallback(a)),
      ...scan.adapters.where(fallback),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.lastMessage != null) ...[
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Last session ended'),
              subtitle: Text(widget.lastMessage!),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            Expanded(child: Text('Adapters', style: t.textTheme.titleLarge)),
            if (scan.scanning)
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            FilledButton.tonalIcon(
              onPressed: scan.scanning
                  ? null
                  : () => ref.read(scanProvider.notifier).scan(),
              icon: const Icon(Icons.refresh),
              label: const Text('Scan'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final e in scan.errors)
          ListTile(
            leading: Icon(Icons.warning_amber, color: t.colorScheme.error),
            title: Text(e),
          ),
        if (scan.adapters.isEmpty && !scan.scanning)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('No adapters found.')),
          ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, a) in adapters.indexed) ...[
                if (i > 0) const Divider(),
                ListTile(
                  key: ValueKey('adapter-${a.kind.name}-${a.id}'),
                  leading: Icon(switch (a.kind) {
                    LinkKind.ble || LinkKind.classic => Icons.bluetooth,
                    LinkKind.serial => Icons.usb,
                    LinkKind.demo => Icons.science_outlined,
                  }),
                  title: Text(a.name),
                  subtitle: Text(
                    [
                      a.kind.label,
                      if (fallback(a)) 'try the Classic entry first',
                      if (a.rssi != null) '${a.rssi} dBm',
                      if (a.kind == LinkKind.serial) a.id,
                    ].join(' · '),
                  ),
                  trailing: a.likelyObd
                      ? const Chip(
                          label: Text('OBD'),
                          visualDensity: VisualDensity.compact,
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: () => ref.read(connectionProvider).connect(a),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(hint, style: t.textTheme.bodySmall),
        if (!ref.watch(settingsProvider).demoMode) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => ref
                  .read(settingsProvider.notifier)
                  .set(ref.read(settingsProvider).copyWith(demoMode: true)),
              icon: const Icon(Icons.science_outlined),
              label: const Text('No adapter handy? Add the demo car'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Connected extends ConsumerWidget {
  const _Connected({required this.status});
  final ObdStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final s = status;
    final live = ref.watch(liveDataProvider);
    final garage = ref.watch(settingsProvider);
    final us = garage.usUnits;
    final file = ref.read(connectionProvider).currentFile;
    final volts = live.values['adapter_v'];
    final mil = live.values['mil']?.value;
    final notReady = live.values['monitors_incomplete']?.value;

    Widget row(String label, String? value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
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

    Widget card(String title, List<Widget> children) => Card(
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
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('disconnect'),
              onPressed: () => ref.read(connectionProvider).disconnect(),
              icon: const Icon(Icons.stop),
              label: const Text('Stop and save'),
            ),
            OutlinedButton.icon(
              onPressed: () => context.go('/live'),
              icon: const Icon(Icons.speed),
              label: const Text('Live data'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (s.phase != Phase.logging) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
          if (s.message != null) Text(s.message!),
          const SizedBox(height: 12),
        ],
        card('Vehicle', [
          row('Car', garage.car.name),
          if (s.vin != null && garage.carWithVin(s.vin!) == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      "This car is not in your garage, so it is using "
                      "${garage.car.name}'s settings.",
                      style: t.textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('open-garage'),
                    onPressed: () => context.go('/settings/garage'),
                    child: const Text('Garage'),
                  ),
                ],
              ),
            ),
          row('VIN', s.vin),
          row('Protocol', s.protocol?.name),
          row('Controllers', s.ecus.isEmpty ? null : s.ecus.join(', ')),
          row(
            'Parameters',
            s.supportedPids.isEmpty
                ? null
                : '${s.supportedPids.length} supported',
          ),
          row(
            'Battery',
            volts == null
                ? null
                : '${showValue('adapter_v', volts.value, us: us).text} V',
          ),
        ]),
        const SizedBox(height: 12),
        card('Trouble codes', [
          if (mil != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                mil == true
                    ? 'Check engine light is on'
                    : 'Check engine light is off',
              ),
            ),
          DtcList(
            vin: s.vin,
            codes: {
              for (final k in DtcKind.values)
                if (s.dtcs[k] != null) k.name: s.dtcs[k]!,
            },
          ),
          if (s.freezeDtc != null)
            Text(
              'Freeze frame stored for ${s.freezeDtc} (saved in the log)',
              style: t.textTheme.bodySmall,
            ),
          if (s.phase == Phase.logging)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('clear-codes'),
                onPressed: () => _clearCodes(context, ref),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Clear codes…'),
              ),
            ),
          if (notReady is String && notReady.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Monitors not ready: $notReady',
                style: t.textTheme.bodySmall,
              ),
            ),
        ]),
        const SizedBox(height: 12),
        card('Adapter', [
          row('Name', s.adapter?.name),
          row('Connection', s.adapter?.kind.label),
          row('Firmware', s.elmVersion),
          row(
            'Queries',
            '${s.queries}${s.failures > 0 ? ' (${s.failures} without an answer)' : ''}',
          ),
          if (file != null) row('Log file', p.basename(file.path)),
        ]),
      ],
    );
  }
}

/// The one thing the app does that changes the car, so it explains itself
/// and wants a deliberate yes.
Future<void> _clearCodes(BuildContext context, WidgetRef ref) async {
  final rpm = ref.read(liveDataProvider).values['rpm']?.number ?? 0;
  final yes = await showDialog<bool>(
    context: context,
    builder: (_) => _ClearCodesDialog(engineRunning: rpm > 0),
  );
  if (yes != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final failure = await ref.read(controllerProvider).clearCodes();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        failure == null
            ? 'Codes cleared. The lists were read again.'
            : 'Not cleared: $failure.',
      ),
    ),
  );
}

class _ClearCodesDialog extends StatefulWidget {
  const _ClearCodesDialog({required this.engineRunning});
  final bool engineRunning;

  @override
  State<_ClearCodesDialog> createState() => _ClearCodesDialogState();
}

class _ClearCodesDialogState extends State<_ClearCodesDialog> {
  var _understood = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      title: const Text('Clear trouble codes?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This tells the car to erase its stored and pending codes and '
              'switch the check engine light off. It also erases:\n\n'
              '• the freeze frame, the snapshot from when the code set\n'
              '• the readiness monitors, which take days of driving to '
              'complete again; until then the car can fail an emissions '
              'inspection\n\n'
              'It does not fix anything. If the fault is still there the '
              'code comes back. Permanent codes stay until the car clears '
              'them itself.\n\n'
              'What the car reported so far is already saved in this '
              "session's log.",
            ),
            if (widget.engineRunning)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'The engine is running. Most cars only accept this with '
                  'the engine off and the ignition on.',
                  style: TextStyle(color: t.colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('clear-understood'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: (v) => setState(() => _understood = v ?? false),
              title: const Text('I understand what will be erased'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('clear-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: t.colorScheme.error,
            foregroundColor: t.colorScheme.onError,
          ),
          onPressed: _understood ? () => Navigator.pop(context, true) : null,
          child: const Text('Clear codes'),
        ),
      ],
    );
  }
}
