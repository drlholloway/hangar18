# Hangar 18 (OBD2Tech)

Flutter app that connects to an ELM327-style OBD-II adapter over Bluetooth,
records everything the car says to a session log, and saves it so the log
can be analyzed later (by Claude, a spreadsheet, anything). Targets Android
and macOS first; the layout leaves room for Linux, iOS and Windows.
Product name **Hangar 18** (where the recovered craft gets examined);
internal identifiers (`obd2_*` packages, `obd2tech` app,
`dev.laneholloway.obd2tech` bundle id, the `OBD2Tech` repo directory) are
unchanged.

Read `PLAN.md` first (design, decisions, what is and is not verified), then
`docs/TODO.md` for open work. `docs/log-format.md` is the contract for the
session log. `CHANGELOG.md` becomes the release notes.

## Layout

Pub workspace, mirroring Sightings (`../DC75Workbench`), Fretman
(`../FretboardTrainer`) and Geas (`../Geas`); dependencies flow strictly
downward.

- `packages/obd2_protocol/` — pure Dart, no I/O: ELM327 reply parsing,
  ISO-TP reassembly, the PID table and decoders, trouble codes, and the
  read-only command policy.
- `packages/obd2_transport/` — `ObdLink` (a byte pipe to an adapter),
  `ElmChannel` (one command at a time, reply up to the `>` prompt), the
  serial-port link (`dart:io` + `stty`), the simulated car, a scripted fake.
- `packages/obd2_log/` — the session log: records, writer, reader, summary,
  CSV, re-decode.
- `packages/obd2_device/` — `Elm327` client and `ObdController`: adapter
  setup, wait for the car, snapshot, polling loop, recording.
- `tools/obd2_cli/` — `obd2`: summarize / csv / redecode a log, list serial
  ports, record from a serial port or the demo car.
- `apps/obd2tech/assets/cars/` — manufacturer-data definitions per car,
  and `profiles.json`: which VINs get which defaults (definitions, grouped
  requests) the first time they connect (`services/car_profiles.dart`).
  The app is being written for a 2014 Subaru Forester 2.5; that file is
  the one that matters. When a shipped file changes, raise the profile's
  `revision` so cars that already have it get the new set, and list any
  dropped key under `retired_keys` so saved copies are still recognized
  as the app's. `subaru_forester_2014_fb25_discovery.json` is that set
  plus every identifier the car lists that has no name yet, as raw
  numbers (`x7e0_…`, `x7e1_…`); when one is worked out it moves to the
  usual file under a real key and leaves the discovery one.
- `packaging/icon/make_icon.py` — draws the icon masters (Pillow).
- `apps/obd2tech/` — Flutter app (Riverpod, go_router, shared_preferences).
  Holds the links that need plugins: `BleLink` (universal_ble) and
  `AndroidClassicLink` with its Kotlin bridge `ClassicBridge.kt`. Also
  Android's `RecordingService.kt`, the foreground service that keeps a
  session alive with the screen off. Charts are `widgets/stacked_chart.dart`
  (a `CustomPainter`: lanes of one or two signals, state strips, pinch
  zoom) and `widgets/route_map.dart`. `services/settings.dart` holds the
  garage: per-car settings live on `Car`, and `Settings` exposes the
  active car's so most code never notices.

## Commands

```sh
just get           # dart pub get for the workspace
just test          # every package's tests + the app's widget tests
just analyze       # dart analyze + flutter analyze
just run-macos     # or run-android
just screenshots   # re-render docs/screenshots from the widget test
just icons         # redraw the icon and regenerate every platform's icon set
just summarize FILE            # digest a session log (add --json)
just log --demo --seconds 20   # record from the simulated car
just log --port /dev/cu.OBDII  # record from a paired adapter on the Mac
just ports
just pull-logs     # copy the phone's Documents/Hangar18 here over USB (adb)
```

Shell PATH needs `/opt/homebrew/bin` for `flutter` and `just`. No adapter?
Turn on **Demo car** in Settings (or `just log --demo`): a simulated car
with a lean bank 1 and a misfire code that appears after 45 seconds. Run
`dart format .`, `just analyze` and `just test` before finishing a change.

## Analyzing a session log

Logs are `obd_YYYYMMDD_HHMMSS.obd.jsonl`: on the Mac in
`~/Documents/Hangar18/`, on Android in the app's external files folder
(`Android/data/dev.laneholloway.obd2tech/files/sessions`) or wherever the
Share button sent them. To look at one:

1. `just summarize <file>` for codes, freeze frame, per-signal min / mean /
   max with when they occurred, fuel trims by operating condition, state
   changes, the driver's marks, and link errors. Start here; it is usually enough to know where to look.
2. Read the raw lines around the moments that matter (`ms` is milliseconds
   from the start; marks are `"t":"note"`). `jq` works line by line.
3. `just csv <file> --fill -o out.csv` (via `obd2 csv`) for plotting.

Values in logs are always metric, as the standard defines them. If a decoded
value looks wrong, trust `rx` (the adapter's raw reply) over `d`, fix the
decoder, and `obd2 redecode` regenerates the values.

## Hard rules (safety)

- **The app only reads, with one exception the user asked for: clearing
  codes.** `checkCommand` in `obd2_protocol` is the gate for everything
  else: services 01, 02, 03, 05, 06, 07, 09 and 0A, UDS 22 for exactly one
  identifier (manufacturer data), plus a short list of harmless AT commands
  (among them `ATSH` and `ATCP`, which address one module on 11-bit or
  29-bit CAN). No actuator tests (08), no
  other UDS service, nothing that writes the adapter's EEPROM. `ElmChannel`
  applies it before anything is queued and tests pin it. Do not loosen it
  without the user asking for a specific command, and then add that one.
- **Clearing codes (04) never goes through `checkCommand`**, which still
  refuses it. The only path is `ElmChannel.sendClearCodes` →
  `Elm327.clearCodes` → `ObdController.clearCodes`, reached from the
  Vehicle screen's dialog after the user ticks "I understand" and confirms.
  Nothing else may call it: not the CLI, not a retry, not a setting.
- GPS is recorded only when the user turns it on (off by default); the
  position goes into the log and nowhere else.
- No telemetry, accounts or network calls. Logs stay on the device until
  the user shares them or turns on the copy to a folder (Android's shared
  `Documents/Hangar18`; the desktop app imports from a folder). Syncing is
  left to whatever the user runs on that folder; the route map draws no
  tiles. A log contains the VIN, and the route if GPS was
  on; never commit a real one
  (`*.obd.jsonl` is gitignored except synthetic test fixtures).

## Conventions

- American spelling in code, UI text, docs and commits.
- Signal keys (`rpm`, `coolant_c`, `stft_b1`) are a contract with every log
  already written. Do not rename one without saying so in the changelog.
- The log format only grows: new record types and keys are fine, readers
  skip what they do not know. Changing the meaning of an existing one means
  bumping `logFormatVersion`.
- Raw reply lines are stored verbatim next to the decoded values, so a
  decoder fix can be applied to old logs.
- Decoder changes for real-world quirks need the raw lines that showed the
  problem as a test case (copy them from a log's `rx`).
- Shutdown paths do not `await` `StreamSubscription.cancel()` or
  `StreamController.close()`: under a widget test's fake clock those never
  complete and the session hangs.
- Painters take their base `TextStyle` from the theme so test renders use
  the loaded font.
- Add a line under **Unreleased** in `CHANGELOG.md` for anything users
  would notice.

## Git

Commit only when asked. Public at `drlholloway/hangar18`, under
AGPL-3.0-only like Sightings (the owner's choice on 2026-12-07, an
exception to the usual PolyForm Shield): `LICENSE` is the unmodified text,
`NOTICE` the copyright. Dependencies must be AGPL-3.0-compatible; all
current ones are BSD, MIT or Apache licensed.

Releases: bump `version` in `apps/obd2tech/pubspec.yaml`, date the
changelog section, commit, tag `vX.Y.Z` and push the tag.
`.github/workflows/release.yml` builds the signed APK and the macOS zip
and publishes the release with that version's changelog section as notes.
The Android signing key lives outside the repo in `~/.config/hangar18/`
(keystore and `key.properties`; `apps/obd2tech/android/key.properties` is
a gitignored copy) and in the repository's `ANDROID_*` secrets. Losing it
means no more in-place updates, so never regenerate it. Without
`key.properties` a release build falls back to the debug key.
