import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/format.dart';
import '../../platform/log_transfer.dart';
import '../../services/providers.dart';
import '../../services/settings.dart';

class SessionsScreen extends ConsumerWidget {
  const SessionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider);
    final recording = ref.watch(statusProvider).isConnected
        ? ref.read(connectionProvider).currentFile?.path
        : null;
    final t = Theme.of(context);
    final from = ref.watch(settingsProvider.select((s) => s.importFolder));
    // Older logs have no car name; the VIN finds it in the garage.
    final garage = ref.watch(settingsProvider);
    String? carOf(SessionFile f) =>
        f.car ?? (f.vin == null ? null : garage.carWithVin(f.vin!)?.name);
    final wanted = ref.watch(sessionCarFilterProvider);
    final list = sessions.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not list sessions: $e')),
      data: (all) {
        if (all.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No sessions yet. Every connection is recorded from the '
                'first command to the last, and saved here.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final cars = {for (final f in all) ?carOf(f)}.toList()..sort();
        // A car that no longer has logs cannot stay selected.
        final only = cars.contains(wanted) ? wanted : null;
        final list = [
          for (final f in all)
            if (only == null || carOf(f) == only) f,
        ];
        final rows = RefreshIndicator(
          onRefresh: () async => ref.invalidate(sessionsProvider),
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, i) {
              final s = list[i];
              final live = s.file.path == recording;
              return ListTile(
                leading: Icon(
                  live ? Icons.fiber_manual_record : Icons.description_outlined,
                  color: live ? t.colorScheme.error : null,
                ),
                title: Text(formatDateTime(s.started)),
                subtitle: Text(
                  live
                      ? 'Recording now'
                      : [?carOf(s), formatBytes(s.bytes), s.name].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go(
                  Uri(
                    path: '/sessions/view',
                    queryParameters: {'path': s.file.path},
                  ).toString(),
                ),
              );
            },
          ),
        );
        if (cars.length < 2) return rows;
        return Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  for (final c in [null, ...cars])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        key: ValueKey('sessions-car-${c ?? 'all'}'),
                        label: Text(c ?? 'All cars'),
                        selected: c == only,
                        onSelected: (_) =>
                            ref.read(sessionCarFilterProvider.notifier).show(c),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(child: rows),
          ],
        );
      },
    );
    if (from.isEmpty) return list;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              OutlinedButton.icon(
                key: const ValueKey('import-logs'),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  String text;
                  try {
                    final n = await importLogs(
                      Directory(from),
                      await ref.read(sessionsDirProvider.future),
                    );
                    text = n == 0
                        ? 'Nothing new in $from'
                        : n == 1
                        ? '1 new log brought in'
                        : '$n new logs brought in';
                  } on FileSystemException catch (e) {
                    text = 'Could not read $from: ${e.message}';
                  }
                  ref.invalidate(sessionsProvider);
                  messenger.showSnackBar(SnackBar(content: Text(text)));
                },
                icon: const Icon(Icons.download_outlined),
                label: const Text('Bring in new logs'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  from,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}
