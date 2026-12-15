import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_transport/obd2_transport.dart';

import '../../platform/gps.dart';
import '../../platform/log_transfer.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final set = ref.read(settingsProvider.notifier).set;
    final dir = ref.watch(sessionsDirProvider).value;
    final info = ref.watch(appInfoProvider).value;
    final connected = ref.watch(statusProvider).isConnected;
    final t = Theme.of(context);

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: t.textTheme.titleSmall?.copyWith(color: t.colorScheme.primary),
      ),
    );

    return ListView(
      children: [
        header('Display'),
        SwitchListTile(
          title: const Text('US units'),
          subtitle: const Text(
            'mph, °F and psi on screen. Logs always keep the metric values '
            'the car reports.',
          ),
          value: s.usUnits,
          onChanged: (v) => set(s.copyWith(usUnits: v)),
        ),
        ListTile(
          title: const Text('Theme'),
          trailing: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'system', label: Text('Auto')),
              ButtonSegment(value: 'light', label: Text('Light')),
              ButtonSegment(value: 'dark', label: Text('Dark')),
            ],
            selected: {s.themeMode},
            onSelectionChanged: (v) => set(s.copyWith(themeMode: v.first)),
          ),
        ),
        header('Recording'),
        SwitchListTile(
          title: const Text('Keep the screen on while connected'),
          subtitle: const Text(
            'Not needed to record: on Android a session carries on with '
            'the screen off or another app in front. Turn it on to watch '
            'the live values on a drive.',
          ),
          value: s.keepAwake,
          onChanged: (v) => set(s.copyWith(keepAwake: v)),
        ),
        SwitchListTile(
          key: const ValueKey('record-gps'),
          title: const Text('Record GPS position'),
          subtitle: const Text(
            "Adds this device's position, GPS speed and altitude to each "
            'log. Off by default: a log with it shows where you drove, so '
            'think before sharing one.',
          ),
          value: s.recordGps,
          onChanged: (v) async {
            if (!v) return set(s.copyWith(recordGps: false));
            final messenger = ScaffoldMessenger.of(context);
            final problem = await ref.read(gpsSourceProvider).request();
            if (problem != null) {
              messenger.showSnackBar(SnackBar(content: Text(problem)));
              return;
            }
            await set(ref.read(settingsProvider).copyWith(recordGps: true));
            if (connected) {
              messenger.showSnackBar(
                const SnackBar(
                  content: Text('GPS starts with the next session.'),
                ),
              );
            }
          },
        ),
        header('Car: ${s.car.name}'),
        ListTile(
          key: const ValueKey('garage'),
          leading: const Icon(Icons.garage_outlined),
          title: const Text('Garage'),
          subtitle: Text(
            s.cars.length == 1
                ? 'One car saved. The settings below belong to it.'
                : '${s.cars.length} cars saved. The settings below belong '
                      'to ${s.car.name}.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.go('/settings/garage'),
        ),
        ListTile(
          title: const Text('Manufacturer data'),
          subtitle: Text(() {
            final n = ref.watch(extendedPidsProvider).length;
            return n == 0
                ? 'Values beyond the standard set, defined per car'
                : '$n defined';
          }()),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.go('/settings/extended'),
        ),
        ListTile(
          title: const Text('Signals to record'),
          subtitle: Text(
            s.fastOnly
                ? 'Fast signals only'
                : s.excludedPids.isEmpty
                ? 'Everything the car supports'
                : '${s.excludedPids.length} turned off',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.go('/settings/signals'),
        ),
        header('Logs'),
        if (Platform.isAndroid) ...[
          SwitchListTile(
            key: const ValueKey('copy-to-documents'),
            title: const Text('Copy logs to $documentsFolderName'),
            subtitle: const Text(
              'Puts a copy of each finished log in the shared Documents '
              'folder, where a file manager, a USB cable or a sync app you '
              'already use can pick it up. The app itself sends nothing '
              'anywhere.',
            ),
            value: s.copyToDocuments,
            onChanged: (v) => set(s.copyWith(copyToDocuments: v)),
          ),
          ListTile(
            key: const ValueKey('copy-all'),
            title: const Text('Copy every log there now'),
            trailing: const Icon(Icons.drive_file_move_outline),
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              final logs = await ref.read(sessionsProvider.future);
              var copied = 0;
              String? problem;
              for (final l in logs) {
                final why = await copyLogToDocuments(l.file);
                why == null ? copied++ : problem = why;
              }
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    problem == null
                        ? '$copied in $documentsFolderName'
                        : 'Could not copy: $problem',
                  ),
                ),
              );
            },
          ),
        ] else ...[
          ListTile(
            key: const ValueKey('import-folder'),
            title: const Text('Bring logs in from a folder'),
            subtitle: Text(
              s.importFolder.isEmpty
                  ? "Choose the folder the phone's logs arrive in (a "
                        'synced folder, a USB copy). New ones are copied in '
                        'from the Sessions screen.'
                  : s.importFolder,
            ),
            trailing: s.importFolder.isEmpty
                ? const Icon(Icons.folder_open)
                : IconButton(
                    tooltip: 'Stop using this folder',
                    onPressed: () => set(s.copyWith(importFolder: '')),
                    icon: const Icon(Icons.close),
                  ),
            onTap: () async {
              final picked = await getDirectoryPath(
                confirmButtonText: 'Use this folder',
              );
              if (picked != null) {
                await set(
                  ref.read(settingsProvider).copyWith(importFolder: picked),
                );
              }
            },
          ),
        ],
        ListTile(
          title: const Text('Sessions folder'),
          subtitle: SelectableText(dir?.path ?? '...'),
          trailing: Platform.isMacOS && dir != null
              ? IconButton(
                  tooltip: 'Open in Finder',
                  onPressed: () => Process.run('open', [dir.path]),
                  icon: const Icon(Icons.folder_open),
                )
              : null,
        ),
        header('Adapter'),
        SwitchListTile(
          title: const Text('Demo car'),
          subtitle: Text(
            connected
                ? 'Stop the current session to change this.'
                : 'Adds a simulated car to the adapter list: a lean bank 1 and '
                      'a misfire that shows up after 45 seconds.',
          ),
          value: s.demoMode,
          // Changing it rebuilds the link, which would cut a live session.
          onChanged: connected ? null : (v) => set(s.copyWith(demoMode: v)),
        ),
        if (SerialLink.supported)
          ListTile(
            title: const Text('USB serial speed'),
            subtitle: const Text('For USB cables. Bluetooth ports ignore it.'),
            trailing: DropdownButton<int>(
              value: s.serialBaud,
              onChanged: connected
                  ? null
                  : (v) => set(s.copyWith(serialBaud: v ?? 38400)),
              items: [
                for (final b in const [9600, 38400, 115200])
                  DropdownMenuItem(value: b, child: Text('$b')),
              ],
            ),
          ),
        ListTile(
          title: const Text('Adapter console'),
          subtitle: const Text('Raw commands and replies'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.go('/settings/console'),
        ),
        header('About'),
        ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/icon/icon_256.png',
              width: 44,
              height: 44,
            ),
          ),
          title: Text('Hangar 18 ${info?.version ?? ''}'),
          subtitle: const Text(
            'Reads and records. The only thing it can change on the car is '
            'clearing codes, and only when you ask and confirm. No '
            'accounts, no network: logs stay on this device until you '
            'share or copy them.',
          ),
        ),
      ],
    );
  }
}
