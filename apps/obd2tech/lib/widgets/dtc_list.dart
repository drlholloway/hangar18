import 'package:material_ui/material_ui.dart';

import '../app/format.dart';
import '../app/theme.dart';

/// Trouble codes with their list (stored, pending, permanent) and a hint.
class DtcList extends StatelessWidget {
  const DtcList({super.key, required this.codes, this.vin});

  /// The car's VIN, for the maker's own codes.
  final String? vin;

  /// kind -> codes; a kind that is absent was not read.
  final Map<String, Iterable<String>> codes;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final rows = <Widget>[];
    for (final e in codes.entries) {
      for (final c in e.value) {
        final hint = dtcHint(c, vin: vin);
        rows.add(
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.error_outline,
              color: e.key == 'pending' ? warnColor : faultColor,
            ),
            title: Text(
              c,
              style: t.textTheme.titleMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            subtitle: hint == null ? null : Text(hint),
            trailing: Text(e.key, style: t.textTheme.labelMedium),
          ),
        );
      }
    }
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              codes.isEmpty ? Icons.help_outline : Icons.check_circle_outline,
              color: codes.isEmpty ? t.colorScheme.outline : okColor,
            ),
            const SizedBox(width: 12),
            Text(codes.isEmpty ? 'Not read yet' : 'No trouble codes'),
          ],
        ),
      );
    }
    return Column(children: rows);
  }
}
