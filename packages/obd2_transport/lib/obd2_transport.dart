/// Byte links to an ELM327 adapter and the command channel on top of them.
/// Links that need Flutter plugins (Bluetooth LE, Android Bluetooth Classic)
/// live in the app; everything here is plain Dart.
library;

export 'src/channel.dart';
export 'src/link.dart';
export 'src/scripted_link.dart';
export 'src/serial_link.dart';
export 'src/simulated_car.dart';
export 'src/simulated_link.dart';
