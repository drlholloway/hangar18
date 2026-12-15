import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../services/car_profiles.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';

/// The saved cars. Each keeps its own signals to record, request grouping,
/// manufacturer data and chart; the active one is what Settings edits. A
/// car is picked automatically when its VIN is read on connecting.
class GarageScreen extends ConsumerWidget {
  const GarageScreen({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, Car? car) async {
    final result = await showDialog<_CarEdit>(
      context: context,
      builder: (_) => _CarDialog(
        car: car,
        canDelete: car != null && ref.read(settingsProvider).cars.length > 1,
      ),
    );
    if (result == null) return;
    final notifier = ref.read(settingsProvider.notifier);
    final profiles = ref.read(carProfilesProvider).value ?? const [];
    if (car == null) {
      final added = await notifier.addCar(name: result.name, vin: result.vin);
      final withNotes = added.copyWith(notes: result.notes);
      await notifier.updateCar(
        profileFor(profiles, result.vin)?.applyTo(withNotes) ?? withNotes,
      );
    } else if (result.delete) {
      await notifier.removeCar(car.id);
    } else {
      // Read again: the entry may have changed while the dialog was open.
      final now = ref
          .read(settingsProvider)
          .cars
          .firstWhere((c) => c.id == car.id, orElse: () => car);
      final edited = now.copyWith(
        name: result.name,
        vin: result.vin,
        notes: result.notes,
      );
      await notifier.updateCar(
        profileFor(profiles, result.vin)?.applyTo(edited) ?? edited,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final status = ref.watch(statusProvider);
    final t = Theme.of(context);
    final vin = status.isConnected ? status.vin : null;
    final stranger = vin != null && s.carWithVin(vin) == null;
    final profiles = ref.watch(carProfilesProvider).value ?? const [];

    String about(Car c) {
      final parts = [
        c.vin.isEmpty ? 'VIN not read yet' : c.vin,
        for (final p in profiles)
          if (p.id == c.profile) 'defaults for the ${p.name}',
        if (c.extendedJson.trim().isNotEmpty) 'manufacturer data',
        if (c.fastOnly)
          'fast signals only'
        else if (c.excludedPids.isNotEmpty)
          '${c.excludedPids.length} signals off',
        if (c.groupRequests) 'grouped requests',
      ];
      return [parts.join(' · '), if (c.notes.isNotEmpty) c.notes].join('\n');
    }

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to settings',
              onPressed: () => context.go('/settings'),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(child: Text('Garage', style: t.textTheme.titleMedium)),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                key: const ValueKey('garage-add'),
                onPressed: () => _edit(context, ref, null),
                icon: const Icon(Icons.add),
                label: const Text('Add a car'),
              ),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'Each car keeps its own signals to record, request '
                  'grouping, manufacturer data and chart. Settings edits '
                  'the selected car. On connecting, the car whose VIN '
                  'matches is selected for you. A car the app knows (so '
                  'far the 2014 Subaru Forester 2.5) is given its '
                  'manufacturer data and settings the first time.',
                  style: t.textTheme.bodySmall,
                ),
              ),
              if (stranger)
                Card(
                  margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: ListTile(
                    leading: const Icon(Icons.directions_car_outlined),
                    title: const Text('The connected car is not saved'),
                    subtitle: Text(vin),
                    trailing: FilledButton.tonal(
                      key: const ValueKey('garage-add-connected'),
                      onPressed: () async {
                        final notifier = ref.read(settingsProvider.notifier);
                        final added = await notifier.addCar(
                          name: 'Car ${s.cars.length + 1}',
                          vin: vin,
                        );
                        final profile = profileFor(profiles, vin);
                        if (profile != null) {
                          await notifier.updateCar(profile.applyTo(added));
                        }
                      },
                      child: const Text('Add it'),
                    ),
                  ),
                ),
              for (final c in s.cars)
                ListTile(
                  key: ValueKey('car-${c.id}'),
                  leading: Icon(
                    c.id == s.car.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: c.id == s.car.id ? t.colorScheme.primary : null,
                  ),
                  title: Text(c.name),
                  subtitle: Text(about(c)),
                  isThreeLine: c.notes.isNotEmpty,
                  trailing: IconButton(
                    key: ValueKey('car-edit-${c.id}'),
                    tooltip: 'Edit ${c.name}',
                    onPressed: () => _edit(context, ref, c),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  onTap: () =>
                      ref.read(settingsProvider.notifier).selectCar(c.id),
                ),
              if (status.isConnected)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    'Switching cars mid-session changes what is polled '
                    'right away; manufacturer data follows from the next '
                    'session.',
                    style: t.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CarEdit {
  const _CarEdit(this.name, this.vin, this.notes, {this.delete = false});
  final String name, vin, notes;
  final bool delete;
}

class _CarDialog extends StatefulWidget {
  const _CarDialog({required this.car, required this.canDelete});
  final Car? car;
  final bool canDelete;

  @override
  State<_CarDialog> createState() => _CarDialogState();
}

class _CarDialogState extends State<_CarDialog> {
  late final _name = TextEditingController(text: widget.car?.name ?? '');
  late final _vin = TextEditingController(text: widget.car?.vin ?? '');
  late final _notes = TextEditingController(text: widget.car?.notes ?? '');

  @override
  void dispose() {
    _name.dispose();
    _vin.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(
      context,
      _CarEdit(name, _vin.text.trim().toUpperCase(), _notes.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.car == null ? 'Add a car' : 'Edit car'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('car-name'),
            controller: _name,
            autofocus: widget.car == null,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: '2014 Forester',
            ),
            onSubmitted: (_) => _done(),
          ),
          TextField(
            key: const ValueKey('car-vin'),
            controller: _vin,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'VIN',
              helperText: 'Leave empty: it is filled in on connecting.',
            ),
          ),
          TextField(
            key: const ValueKey('car-notes'),
            controller: _notes,
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
        ],
      ),
    ),
    actions: [
      if (widget.canDelete)
        TextButton(
          key: const ValueKey('car-delete'),
          onPressed: () =>
              Navigator.pop(context, const _CarEdit('', '', '', delete: true)),
          child: const Text('Remove'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('car-save'),
        onPressed: _done,
        child: const Text('Save'),
      ),
    ],
  );
}
