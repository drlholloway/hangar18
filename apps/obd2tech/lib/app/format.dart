import 'package:obd2_protocol/obd2_protocol.dart';

/// A value ready to show: text plus its unit symbol.
typedef Shown = ({String text, String unit});

/// Signals the standard table does not know: the user's
/// manufacturer-specific definitions. Kept here so every label and unit on
/// screen comes from one place; set by `extendedPidsProvider`.
Map<String, SignalDef> extraSignals = const {};

SignalDef? _def(String key) => signalTable[key] ?? extraSignals[key];

/// A number in the units the screen uses.
typedef Converted = ({double value, String unit, int decimals});

/// Converts a metric value to US customary units when [us] is set. Logs
/// keep the standard's metric units; only the screen converts.
Converted convertValue(
  String key,
  num value, {
  required bool us,
  String? unit,
}) {
  final def = _def(key);
  final u = unit ?? def?.unit ?? '';
  var v = value.toDouble();
  var outUnit = u;
  var decimals = def?.decimals ?? (v == v.roundToDouble() ? 0 : 1);
  if (us) {
    switch (u) {
      case 'km/h':
        v *= 0.621371;
        outUnit = 'mph';
      case 'km':
        v *= 0.621371;
        outUnit = 'mi';
      case 'm':
        v *= 3.28084;
        outUnit = 'ft';
        decimals = 0;
      case '°C':
        v = v * 9 / 5 + 32;
        outUnit = '°F';
      case 'kPa':
        v *= 0.1450377;
        outUnit = 'psi';
        decimals = 1;
      case 'L/h':
        v *= 0.264172;
        outUnit = 'gal/h';
    }
  }
  return (value: v, unit: outUnit, decimals: decimals);
}

/// Formats a decoded value for display.
Shown showValue(String key, Object value, {required bool us, String? unit}) {
  if (value is bool) return (text: value ? 'on' : 'off', unit: '');
  if (value is! num) return (text: '$value', unit: '');
  final c = convertValue(key, value, us: us, unit: unit);
  return (text: c.value.toStringAsFixed(c.decimals), unit: c.unit);
}

/// The label for a signal key, falling back to the key itself.
String signalLabel(String key, [String? fromLog]) =>
    _def(key)?.label ?? fromLog ?? key;

/// `1:02:03` or `2:03`.
String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String formatBytes(int n) => n < 1024
    ? '$n B'
    : n < 1024 * 1024
    ? '${(n / 1024).toStringAsFixed(0)} kB'
    : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// `Dec 6, 2026 7:30 PM`
String formatDateTime(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '${_months[t.month - 1]} ${t.day}, ${t.year} '
      '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// What a trouble code means, in plain language: the specific
/// description for a generic code or one of the maker's own (known from
/// [vin]), otherwise the family it belongs to.
String? dtcHint(String code, {String? vin}) => describeDtc(code, vin: vin);
