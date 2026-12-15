import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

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

/// The shell's pages have no Scaffold of their own, and the page transition
/// paints an opaque background over the shell's. A transparent Material on
/// each page keeps list tiles' ink and highlights above that background.
Widget _page(Widget screen) =>
    Material(type: MaterialType.transparency, child: screen);

GoRouter buildRouter() => GoRouter(
  initialLocation: '/vehicle',
  routes: [
    ShellRoute(
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        GoRoute(
          path: '/vehicle',
          builder: (c, s) => _page(const VehicleScreen()),
        ),
        GoRoute(path: '/live', builder: (c, s) => _page(const LiveScreen())),
        GoRoute(
          path: '/sessions',
          builder: (c, s) => _page(const SessionsScreen()),
          routes: [
            GoRoute(
              path: 'view',
              builder: (c, s) => _page(
                SessionDetailScreen(path: s.uri.queryParameters['path'] ?? ''),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/settings',
          builder: (c, s) => _page(const SettingsScreen()),
          routes: [
            GoRoute(
              path: 'garage',
              builder: (c, s) => _page(const GarageScreen()),
            ),
            GoRoute(
              path: 'signals',
              builder: (c, s) => _page(const SignalsScreen()),
            ),
            GoRoute(
              path: 'extended',
              builder: (c, s) => _page(const ExtendedScreen()),
            ),
            GoRoute(
              path: 'console',
              builder: (c, s) => _page(const ConsoleScreen()),
            ),
          ],
        ),
      ],
    ),
  ],
);
