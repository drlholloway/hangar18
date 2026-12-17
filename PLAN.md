# Hangar 18 (OBD2Tech): plan

Design, decisions and status. Open work is indexed in `docs/TODO.md`.

## 1. What it is for

Plug an inexpensive ELM327 adapter into the car, connect from a phone,
drive, and end up with a file that records what the engine controller
reported, precise enough to sit down with afterwards and work out what is
wrong. The app is the recorder; the analysis happens later, with the log and
a tool (`obd2 summarize`) that digests it.

That purpose drives the choices below: record everything raw, never touch
the car, make the file self-describing.

## 2. Architecture

The same shape as Sightings: a pub workspace whose packages depend strictly
downward, with everything that matters in pure Dart so it runs in tests, in
the CLI and on every platform, and a Flutter app that only renders and
supplies the platform-specific links.

```
obd2_protocol   reply parsing, ISO-TP, PID decoders, DTCs, command policy
      |
obd2_transport  ObdLink (bytes) -> ElmChannel (command / reply)
      |          SerialLink, SimulatedLink, ScriptedLink, MultiLink
obd2_log        records, writer, reader, summary, CSV, re-decode
      |
obd2_device     Elm327 client, ObdController (the session state machine)
      |
obd2_cli        summarize / csv / redecode / ports / log
obd2tech (app)  BleLink, AndroidClassicLink + Kotlin bridge, screens
```

**Links.** An adapter is a two-way byte pipe (`ObdLink`). There are four,
and adding a platform means adding or reusing one:

| link | where | how |
| --- | --- | --- |
| `AndroidClassicLink` | Android | Kotlin `BluetoothSocket` (RFCOMM / SPP) bridge; the adapter is paired in system settings |
| `BleLink` | Android, macOS (iOS, Windows later) | `universal_ble`; picks the serial characteristics from a table of known layouts, with a fallback |
| `SerialLink` | macOS, Linux | `dart:io` on `/dev/cu.*` or `/dev/rfcomm*` with `stty` for raw mode; covers paired classic adapters on the Mac and USB cables |
| `SimulatedLink` | everywhere | an ELM327 emulator on a made-up car, for demo mode and tests |

`MultiLink` puts them behind one interface: discovery merges, `open` routes
by the adapter's kind.

**Session.** `ObdController` runs one session per connection:

1. Open the link, write the log header.
2. Set the adapter up (`ATZ`, echo off, spaces off, headers on, automatic
   protocol). Clones reject some of these; only reset and echo-off matter.
3. Wait for the car: ask `0100` until something answers, reading battery
   voltage meanwhile. Ignition off is a state, not an error.
4. Snapshot: protocol, supported PIDs, VIN, stored / pending / permanent
   codes, the freeze frame, and one reading of every supported PID.
5. Poll: fast PIDs every cycle, one slow PID per cycle, codes again every
   minute. A PID that never answers is dropped; a car that stops answering
   sends the session back to step 3.
6. On stop or a lost link: end record, close the file.

## 3. Decisions

- **Read-only, enforced in one place.** `checkCommand` allows the
  diagnostic services that only read and a short list of AT commands;
  everything else throws before it is queued. UDS 22 (one identifier) and
  `ATSH` to an 11-bit address were added for manufacturer data; both only
  read.
- **Clearing codes is the one write, and it is fenced off.** It erases the
  freeze frame and readiness monitors, the evidence this app exists to
  collect, so `checkCommand` still refuses service 04. It has its own call
  chain from a dialog that requires a tick and a confirm, runs between two
  polling requests, and the code lists are read again afterwards so the log
  holds both before and after.
- **Grouped requests are opt-in and self-correcting.** Off by default until
  seen on a real car. On, a PID missing from grouped replies three times is
  asked for alone; a car that never answers a group gets single requests.
- **Manufacturer data is data, not code.** A JSON definition per value
  (identifier, module, bytes, scale, or bits with names for a switch).
  Modules are addressed only on ISO 15765 CAN, where the way back to the
  standard address is known: `ATSH7DF` on 11-bit, `ATCP18` and
  `ATSHDB33F1` on 29-bit. The 29-bit path has only met a scripted adapter.
- **A garage of cars, chosen by VIN.** Per-car: signals to record, request
  grouping, manufacturer data, chart lanes. Everything else is global. The
  controller reads the VIN before it settles what to record and awaits
  `onVin`, so the matching car's settings apply to that very session.
- **Known cars carry defaults, applied once.** `profiles.json` maps a VIN
  prefix and model-year letter to a definitions file and settings. They
  are copied into the garage entry the first time that VIN is seen and
  the entry remembers which profile it had, so the owner's later changes
  are never overwritten. Saved definitions are replaced only when they are
  an older copy of the profile's own.
- **Logs leave the phone as files, not over a network.** Android copies
  finished logs to the shared `Documents/Hangar18` through MediaStore (no
  permission); the desktop app imports from a folder the user picks. Sync,
  if wanted, is whatever the user already runs on that folder. A private
  GitHub repo the way Geas syncs was the other option: it would have put
  an account, a token and network calls into an app that has none, and
  VINs and routes on a server.
- **The route is drawn without a map.** Tiles would be a network call per
  view; the shape of the drive with a scale bar answers "where on the
  drive did it happen" without one.
- **The target car is a 2014 Subaru Forester 2.5 (FB25).** Its definitions
  ship as `apps/obd2tech/assets/cars/subaru_forester_2014_fb25.json`.
  Identifiers and scaling are facts taken from the Subaru Diesel Crew's
  published list (their ParsePID repository, GPLv3, includes a support
  dump from this exact model) and from owners' Torque / ScanGauge settings
  for CVT temperature; none of their code or files is in this repo. Subaru
  announces its service 22 identifiers with bitmaps at 1000, 1020..., so
  the optional scan can list and read them all. It runs a few requests at
  a time between rounds of live data, so recording does not wait for it.
- **GPS is the device's, opt-in, and stays in the log.** A `gps` record
  type; speed and altitude double as signals. Asked for when the switch is
  turned on, never at connect.
- **A session is a connection.** Recording starts when the link opens and
  includes adapter setup, so a misbehaving adapter is diagnosable from the
  log. There is no separate record button to forget.
- **JSON Lines, not SQLite.** The log is for reading by other tools and by
  Claude. Append-only text survives a crash, needs no schema migration,
  diffs, greps and shares as one file. Sightings needed queries across
  thousands of readings; this does not.
- **Raw next to decoded.** Each query stores the adapter's reply lines
  verbatim and the decoded values. Decoders will be wrong for some car; the
  raw lines let old logs be re-decoded.
- **Headers on.** Replies name the ECU that sent them, which matters when
  the engine and transmission controllers both answer.
- **Metric in the log, US on screen by default.** The log stores what the
  standard defines; conversion is display only.
- **Foreground service on Android, with the screen still held on by
  default.** `RecordingService` keeps the process and CPU alive during a
  session; it does no work itself, the session stays in the Flutter engine.
  Until that is confirmed on a phone the screen-on setting stays on too.
- **Charts are lanes.** A shared time axis, each signal scaled to its own
  range, as a data logger shows them: an rpm trace and a fuel trim have
  nothing in common but time. A lane can hold two signals when the point
  is how one follows the other (trim against purge); a selection entry is
  a key, or two joined with `+`. Text states are strips along the top.
  Drawn with a
  `CustomPainter`; no charting dependency.
- **Signal selection excludes, it does not include.** The setting stores
  PIDs to skip, so a new car or a new decoder is recorded in full by
  default, and the start-of-session snapshot ignores it.
- **No Bluetooth Classic plugin.** The maintained ones are thin or
  encumbered; the bridge is 150 lines of Kotlin, the way Sightings does USB.
  `flutter_blue_plus` was passed over for `universal_ble` because of its
  license.

## 4. Status

Built and passing tests (2026-12-06): all four packages, the CLI, and the
app on macOS (debug build) with the screens in `docs/screenshots`.

Verified only against simulations so far:

- The whole session flow, against `SimulatedLink` (unit and widget tests).
- `SerialLink`, against a pseudo-terminal acting as an ELM327.
- Parsing of the reply formats in the tests: CAN 11 and 29 bit, single and
  multi-frame, headers on and off, ISO 9141 / J1850 style lines.

Verified on the car (2026-12-07 and 08, Veepeak classic Bluetooth, Android,
2014 Forester): `AndroidClassicLink`, adapter setup, the snapshot, polling
one PID and several per request, manufacturer reads, GPS, car defaults by
VIN, and `RecordingService`: 26 minutes with the screen off and another
app playing music, no gaps and no link errors.

**Not yet verified on hardware:** the Android copy to Documents (the file
name surviving MediaStore in particular), 29-bit addressing, and clearing
codes on a real car. `BleLink` connected to the Veepeak and recorded for
four minutes, then lost the link; whether it survives the background is
open (see `docs/TODO.md`).
