import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_device/obd2_device.dart';

import '../../app/format.dart';
import '../../app/theme.dart';
import '../../services/providers.dart';

const _destinations = [
  (
    path: '/vehicle',
    icon: Icons.directions_car_outlined,
    selected: Icons.directions_car,
    label: 'Vehicle',
  ),
  (
    path: '/live',
    icon: Icons.speed_outlined,
    selected: Icons.speed,
    label: 'Live',
  ),
  (
    path: '/sessions',
    icon: Icons.folder_outlined,
    selected: Icons.folder,
    label: 'Sessions',
  ),
  (
    path: '/settings',
    icon: Icons.settings_outlined,
    selected: Icons.settings,
    label: 'Settings',
  ),
];

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final loc = GoRouterState.of(context).uri.path;
    final found = _destinations.indexWhere((d) => loc.startsWith(d.path));
    final index = found < 0 ? 0 : found;
    void go(int i) => context.go(_destinations[i].path);

    final body = SafeArea(
      child: Column(
        children: [
          const StatusStrip(),
          Expanded(child: child),
        ],
      ),
    );
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: index,
              onDestinationSelected: go,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selected),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: go,
        destinations: [
          for (final d in _destinations)
            NavigationDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selected),
              label: d.label,
            ),
        ],
      ),
    );
  }
}

/// One line across the top of every screen: what the connection is doing
/// and, while recording, for how long.
class StatusStrip extends ConsumerWidget {
  const StatusStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(statusProvider);
    final t = Theme.of(context);
    final (color, text) = switch (s.phase) {
      Phase.disconnected => (t.colorScheme.outline, 'Not connected'),
      Phase.connecting => (
        warnColor,
        'Connecting to ${s.adapter?.name ?? 'adapter'}',
      ),
      Phase.settingUp => (warnColor, 'Setting up the adapter'),
      Phase.waitingForVehicle => (
        warnColor,
        'Waiting for the car (ignition on?)',
      ),
      Phase.reading => (warnColor, 'Reading vehicle information'),
      Phase.logging => (faultColor, 'Recording'),
    };
    return Material(
      color: t.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(
              s.phase == Phase.logging
                  ? Icons.fiber_manual_record
                  : Icons.circle_outlined,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: t.textTheme.labelLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (s.isConnected && s.started != null) _Elapsed(since: s.started!),
          ],
        ),
      ),
    );
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.since});
  final DateTime since;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _timer = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _timer; // start ticking
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    formatDuration(DateTime.now().difference(widget.since)),
    style: Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
  );
}
