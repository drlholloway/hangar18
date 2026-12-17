import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:obd2_protocol/obd2_protocol.dart';

import '../../services/settings.dart';

/// The demo car's one manufacturer-specific value, as a starting point.
const extendedExample = '''
{"pids": [
  {"key": "demo_oil_c",
   "label": "Oil temperature (demo)",
   "unit": "°C",
   "header": "7E0",
   "did": "1101",
   "offset": 0, "length": 1,
   "scale": 1, "add": -40, "decimals": 0}
]}''';

/// Manufacturer-specific values: which identifiers to read (UDS service
/// 22), from which module, and how the bytes become a number. These differ
/// by make and model, so they are a small JSON file the user pastes in.
class ExtendedScreen extends ConsumerStatefulWidget {
  const ExtendedScreen({super.key});

  @override
  ConsumerState<ExtendedScreen> createState() => _ExtendedScreenState();
}

class _ExtendedScreenState extends ConsumerState<ExtendedScreen> {
  late final _text = TextEditingController(
    text: ref.read(settingsProvider).extendedJson,
  );
  String? _error;
  List<ExtendedPid>? _saved;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _text.text.trim();
    List<ExtendedPid> parsed = const [];
    if (text.isNotEmpty) {
      try {
        parsed = ExtendedPid.parseJson(text);
      } on FormatException catch (e) {
        setState(() {
          _error = e.message;
          _saved = null;
        });
        return;
      }
    }
    await ref
        .read(settingsProvider.notifier)
        .set(ref.read(settingsProvider).copyWith(extendedJson: text));
    setState(() {
      _error = null;
      _saved = parsed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final saved = _saved;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to settings',
              onPressed: () => context.go('/settings'),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text('Manufacturer data', style: t.textTheme.titleMedium),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Text(
                'Cars report more than the standard set (transmission '
                'temperature, oil temperature, boost...), but which '
                'identifier, which module and what scaling differ by make '
                'and model. Paste the definitions for '
                '${ref.watch(settingsProvider.select((s) => s.car.name))} '
                'here, or load a file. Each '
                'is read once at the start of a session and then in '
                'rotation with the slow signals. They are only read, never '
                'written. Changes apply from the next session.',
                style: t.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('extended-json'),
                controller: _text,
                minLines: 8,
                maxLines: 18,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: '{"pids": [ ... ]}',
                  errorText: _error,
                  errorMaxLines: 4,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('extended-save'),
                    onPressed: _save,
                    child: const Text('Check and save'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('extended-load'),
                    onPressed: () async {
                      final file = await openFile(
                        acceptedTypeGroups: const [
                          XTypeGroup(
                            label: 'Definitions',
                            extensions: ['json', 'txt'],
                            uniformTypeIdentifiers: [
                              'public.json',
                              'public.plain-text',
                            ],
                            mimeTypes: ['application/json', 'text/plain'],
                          ),
                        ],
                      );
                      if (file == null) return;
                      String text;
                      try {
                        text = await file.readAsString();
                      } on Exception catch (e) {
                        setState(() => _error = 'could not read the file: $e');
                        return;
                      }
                      setState(() {
                        _text.text = text;
                        _error = null;
                        _saved = null;
                      });
                    },
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('Load a file…'),
                  ),
                  OutlinedButton(
                    key: const ValueKey('extended-forester'),
                    onPressed: () async {
                      final text = await rootBundle.loadString(
                        'assets/cars/subaru_forester_2014_fb25.json',
                      );
                      setState(() {
                        _text.text = text;
                        _error = null;
                        _saved = null;
                      });
                    },
                    child: const Text('2014 Forester 2.5'),
                  ),
                  // The same set plus everything else that car lists, as raw
                  // numbers: for a drive or two, to work out what they are.
                  OutlinedButton(
                    key: const ValueKey('extended-forester-discovery'),
                    onPressed: () async {
                      final text = await rootBundle.loadString(
                        'assets/cars/'
                        'subaru_forester_2014_fb25_discovery.json',
                      );
                      setState(() {
                        _text.text = text;
                        _error = null;
                        _saved = null;
                      });
                    },
                    child: const Text('Forester, with unidentified readings'),
                  ),
                  OutlinedButton(
                    key: const ValueKey('extended-example'),
                    onPressed: () => setState(() {
                      _text.text = extendedExample;
                      _error = null;
                      _saved = null;
                    }),
                    child: const Text('Demo car example'),
                  ),
                ],
              ),
              if (saved != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    saved.isEmpty
                        ? 'Saved: nothing defined.'
                        : [
                            'Saved ${saved.length}:',
                            for (final x in saved) '• ${x.label} (${x.source})',
                          ].join('\n'),
                  ),
                ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const ValueKey('scan-extended'),
                contentPadding: EdgeInsets.zero,
                title: const Text('List what the car offers'),
                subtitle: const Text(
                  'Once each session, asks the engine and transmission '
                  'computers which manufacturer values they have and reads '
                  'each once into the log. Works on Subarus; other makes '
                  'may not answer. Recording starts right away; live data '
                  'is slower for the first minute or two.',
                ),
                value: ref.watch(settingsProvider).scanExtended,
                onChanged: (v) => ref
                    .read(settingsProvider.notifier)
                    .set(ref.read(settingsProvider).copyWith(scanExtended: v)),
              ),
              const SizedBox(height: 16),
              Text(
                'Each entry: "key" (the name in logs), "label", "unit", '
                '"did" (four hex digits), optional "header" (the module to '
                'ask: 7E0 for the engine or 7E1 for the transmission, or '
                'eight digits like 18DA10F1 on cars with 29-bit '
                'addresses), then where the value sits in the reply and '
                'how to scale it: "offset", "length" (1 to 4 bytes), '
                '"signed", "scale", "add". The value is raw × scale + add.\n\n'
                'For a switch or a mode, pick the bits with "bit" (0 is '
                'the lowest) or "mask" (hex), and name the values: '
                '"values": {"0": "off", "1": "on"}. Those show as text and '
                'as a strip on the chart.',
                style: t.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
