import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/router.dart';
import 'app/theme.dart';
import 'services/car_profiles.dart';
import 'services/lifecycle_log.dart';
import 'services/providers.dart';
import 'services/settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: Obd2TechApp()));
}

class Obd2TechApp extends ConsumerStatefulWidget {
  const Obd2TechApp({super.key});

  @override
  ConsumerState<Obd2TechApp> createState() => _Obd2TechAppState();
}

class _Obd2TechAppState extends ConsumerState<Obd2TechApp> {
  final _router = buildRouter();

  // Written into the session, so a log that stops shows whether the app
  // was in front at the time.
  final _lifecycleLog = LifecycleLog();
  late final _lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      final text = _lifecycleLog.next(state);
      if (text != null) ref.read(controllerProvider).addEvent(text);
    },
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    // Keep the long-lived services alive for the life of the app.
    ref.watch(controllerProvider);
    ref.watch(liveDataProvider);
    // Read early, so they are there when a car first connects.
    ref.watch(carProfilesProvider);
    return MaterialApp.router(
      title: 'Hangar 18',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: switch (settings.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      routerConfig: _router,
    );
  }
}
