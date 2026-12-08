# Hangar 18

Record what your car's engine controller reports, over a Bluetooth OBD-II
adapter, and keep it as a plain log you can analyze afterwards. Android and
macOS.

- Connects to ELM327-style adapters: classic Bluetooth and Bluetooth LE on
  Android; Bluetooth LE, paired classic adapters and USB cables on macOS.
- Records every command and reply from the moment it connects: adapter
  setup, VIN, supported parameters, stored / pending / permanent trouble
  codes, the freeze frame, then live data until you stop.
- Live gauges and a live chart: pick the signals, watch them against time.
  Saved sessions chart the same way, with zoom.
- Mark a moment while driving ("stumble", "noise") and it is in the log
  with its timestamp.
- Each session is one JSON Lines file with the raw replies and the decoded
  values side by side. See [docs/log-format.md](docs/log-format.md).
- Reads only, with one deliberate exception: **Clear codes**, behind a
  dialog that says what is erased. Nothing else changes the car.
- Optional: GPS position alongside the data, manufacturer-specific values
  you define for your car, and several values per request for a higher
  sample rate.
- A garage: several cars, each with its own setup, picked by VIN when you
  connect.
- Charts with two signals in a lane, open / closed loop as a strip, pinch
  to zoom; the route of the drive colored by a signal; trouble codes
  described in plain language.
- No accounts, no network. Logs stay on the device until you share them or
  copy them to a folder (Settings → Logs).

## Use

1. Plug the adapter into the car's diagnostic port and turn the ignition on.
2. Classic Bluetooth adapters: pair in the system's Bluetooth settings (the
   PIN is usually 1234 or 0000). Bluetooth LE adapters need no pairing.
3. Open the app, pick the adapter. Recording starts at once.
4. **Stop and save** when done. The session is under **Sessions**: share
   the log, copy a summary, or export CSV.

No adapter? Settings → **Demo car**.

The [wiki](https://github.com/drlholloway/hangar18/wiki) has the full guide:
recording a useful drive, reading the charts, manufacturer data, getting
logs off the phone.

## Analyze a log

```sh
just summarize ~/Documents/Hangar18/obd_20261206_193012.obd.jsonl
```

prints the trouble codes and freeze frame, the range of every signal and
when its extremes occurred, state changes, your marks, and link errors.
`--json` gives the same as JSON; `obd2 csv --fill` gives a table for
plotting.

## Build

Flutter 3.47 or later.

```sh
just get
just test
just run-macos      # or: just run-android
```

The code is a pub workspace: protocol, transport, log and device packages
in pure Dart, a CLI, and the Flutter app. `PLAN.md` has the design.

## License

Hangar 18 is free software under the
[GNU Affero General Public License, version 3 only](LICENSE)
(AGPL-3.0-only); the copyright notice is in `NOTICE`. You may use, build,
modify and share it freely, and if you distribute a changed version you
must publish your changes under the same license.

It talks to your car's computers. It only reads, apart from clearing codes
when you ask, but it comes with no warranty: use it at your own risk, and
not while you should be watching the road.

Hangar 18 is a Cryptid Effects project.
