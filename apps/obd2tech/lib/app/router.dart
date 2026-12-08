import 'package:go_router/go_router.dart';

import '../features/console/console_screen.dart';
import '../features/garage/garage_screen.dart';
import '../features/live/live_screen.dart';
import '../features/sessions/session_detail_screen.dart';
import '../features/sessions/sessions_screen.dart';
import '../features/settings/extended_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/signals_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/vehicle/vehicle_screen.dart';

GoRouter buildRouter() => GoRouter(
  initialLocation: '/vehicle',
  routes: [
    ShellRoute(
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        GoRoute(path: '/vehicle', builder: (c, s) => const VehicleScreen()),
        GoRoute(path: '/live', builder: (c, s) => const LiveScreen()),
        GoRoute(
          path: '/sessions',
          builder: (c, s) => const SessionsScreen(),
          routes: [
            GoRoute(
              path: 'view',
              builder: (c, s) => SessionDetailScreen(
                path: s.uri.queryParameters['path'] ?? '',
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/settings',
          builder: (c, s) => const SettingsScreen(),
          routes: [
            GoRoute(path: 'garage', builder: (c, s) => const GarageScreen()),
            GoRoute(path: 'signals', builder: (c, s) => const SignalsScreen()),
            GoRoute(
              path: 'extended',
              builder: (c, s) => const ExtendedScreen(),
            ),
            GoRoute(path: 'console', builder: (c, s) => const ConsoleScreen()),
          ],
        ),
      ],
    ),
  ],
);
