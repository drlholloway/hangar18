# TODO

Short index of open work. Design and decisions are in `../PLAN.md`.

## Next

- [x] **First run against a real car** (2026-12-07): Veepeak classic
      Bluetooth on Android, 2014 Forester, 16 minutes, 11,571 queries, no
      link errors, mean reply 84 ms. `AndroidClassicLink` works. Still
      untried: the Mac serial route and a BLE adapter.
- [x] Recording carries on with the screen off and another app in front:
  confirmed on the Forester over classic Bluetooth (26 minutes, no gaps,
  2026-12-08).
- [ ] Bluetooth LE to the Veepeak: the one session that used it lost the
  link after 4:17 and the owner reported it stopping in the background.
  Cause unknown. Needs a 0.2.3 log (it records background/foreground)
  taken over LE.
- [ ] On the phone, check what this session added: "Copy logs to
      Documents/Hangar18" (does the file arrive, and keep its
      `.obd.jsonl` name?), pinch zoom on a session chart, and loading a
      definitions file.
- [ ] Forester, from the 2026-12-07 drive: `cvt_c` (1017 at 7E1) is
      refused with "request out of range", and `alt_duty_pct` (10B2) read
      67 on every sample. Find the real identifiers from a session with
      "List what the car offers" on, then fix the definitions file. The
      other ten values answered and looked plausible; grouped requests
      and GPS worked.

## Later

- [ ] **P0172 on the Forester** (the reason for the app): four drives,
      no code back, total trim about -4% everywhere. Still wanted: a drive
      from fully cold.
- [x] GPS keeps arriving with the screen off on Android: 308 fixes at
  a steady 5 s over the same drive.
- [ ] Linux, iOS and Windows targets. BLE works through the same plugin;
      classic Bluetooth is a serial port on Linux and unavailable on iOS.
- [ ] Manufacturer data on a 29-bit car, and the start-of-session scan
      there (it only walks 11-bit modules today).
- [ ] Code descriptions for more makers' own codes (Subaru's P1xxx are in),
      and Subaru's chassis and network codes.
- [ ] Widget tests for the sessions list's car filter and the adapter
      list's Classic-first order (both are untested UI).
- [ ] The macOS zip from the release workflow has not been opened on a
      Mac yet.
