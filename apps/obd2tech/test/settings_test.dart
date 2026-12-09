import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd2tech/services/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('per-car switches survive a restart', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    var c = ProviderContainer();
    c.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final n = c.read(settingsProvider.notifier);
    await n.set(
      c
          .read(settingsProvider)
          .copyWith(scanExtended: true, groupRequests: true, recordGps: true),
    );
    await n.updateCar(
      c
          .read(settingsProvider)
          .car
          .copyWith(vin: 'X', name: 'Renamed', profile: 'p'),
    );
    c.dispose();
    c = ProviderContainer();
    c.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final s = c.read(settingsProvider);
    expect(s.scanExtended, isTrue);
    expect(s.groupRequests, isTrue);
    expect(s.recordGps, isTrue);
    expect(s.car.name, 'Renamed');
  });
}
