# TODO

Short index of open work. Design and decisions are in `../PLAN.md`.

## Next

- [x] **First run against a real car** (2026-12-07): Veepeak classic
      Bluetooth on Android, 2014 Forester, 16 minutes, 11,571 queries, no
      link errors, mean reply 84 ms. `AndroidClassicLink` works. Still
      untried: the Mac serial route and a BLE adapter.
- [ ] Polling one PID per request gave each fast signal under one sample
      a second on that run (821 samples in 16 minutes). Try "Several
      values per request" and a shorter signal list.
- [x] Recording carries on with the screen off and another app in front:
  confirmed on the Forester over classic Bluetooth (26 minutes, no gaps,
  2026-12-08).
- [ ] Bluetooth LE to the Veepeak: the one session that used it lost the
  link after 4:17 and the owner reported it stopping in the background.
  Cause unknown. Needs a 0.2.3 log (it records background/foreground)
  taken over LE.
      The foreground service (`RecordingService.kt`) is written and builds
      but has never run on a device. Once it is confirmed, the "keep the
      screen on" setting can default to off.
- [ ] On the phone, check what this session added: "Copy logs to
      Documents/Hangar18" (does the file arrive, and keep its
      `.obd.jsonl` name?), pinch zoom on a session chart, loading a
      definitions file, and the garage picking the Forester by VIN.
- [ ] Forester, from the 2026-12-07 drive: `cvt_c` (1017 at 7E1) is
      refused with "request out of range", and `alt_duty_pct` (10B2) read
      67 on every sample. Find the real identifiers from a session with
      "List what the car offers" on, then fix the definitions file. The
      other ten values answered and looked plausible; grouped requests
      and GPS worked.
- [ ] Android release signing and a `release` workflow like Sightings'.

## Later

- [ ] Try "Several values per request" on a real car and adapter, then
      decide whether it can default to on.
- [ ] **P0172 on the Forester** (the reason for the app): from the first
      logs, read the fuel-trim-by-condition table, air flow at warm idle,
      purge command against trim, warm-up time, and the freeze frame.
- [ ] **2014 Forester 2.5, first session:** load the Forester definitions,
      turn on "List what the car offers", record a cold start and a drive.
      Then check `cvt_c` against coolant temperature when cold, confirm the
      other eleven values look sane, and use the scan's raw replies
      (`extended_dids_7E0` / `_7E1` and the `22xxxx` lines) to work out
      identifiers nobody has published; about 87 of the engine's 129 are
      unnamed.
- [x] GPS keeps arriving with the screen off on Android: 308 fixes at
  a steady 5 s over the same drive.
- [ ] Linux, iOS and Windows targets. BLE works through the same plugin;
      classic Bluetooth is a serial port on Linux and unavailable on iOS.
- [ ] Manufacturer data on a 29-bit car, and the start-of-session scan
      there (it only walks 11-bit modules today).
- [ ] Sessions list: show which car each log is from, and filter by car.
- [ ] Code descriptions for manufacturer-specific codes (P1xxx), starting
      with Subaru's.
