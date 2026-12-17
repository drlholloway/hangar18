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
- [ ] Forester: confirm `cvt_c` (10D2 at 7E1, A - 50) on a cold start: it
      should start near ambient and lag the coolant. One more reading
      so far (2026-12-14 scan, recorded by 0.2.4): 0x45, so 19 °C, beside
      28 °C coolant and 8 °C outside. Plausible, but A - 40 would fit that
      one as well (29 °C); a watched warm-up settles it.
- [ ] Forester: a drive with "Forester, with unidentified readings"
      loaded (Settings → Manufacturer data), ideally from cold. The scan
      in the 2026-12-11 log was taken with the engine off and holds one
      reading of each identifier, which is not enough to name any of
      them; the drive gives each about one reading a minute beside the
      known signals. Then name what can be named, add it to the usual set
      (raise the profile's `revision`) and drop it from the discovery
      file. Starting points: engine 10DE read the same byte as 10D2, and
      10DF the same as 1134.
- [ ] One oil-level reading of "low" for about ten seconds while braking
      (2026-12-11, 25:54). Watch whether it repeats.
- [ ] 2026-12-09 had two "app in the background" lines in a row. Likely
      cause: Android showed the app without giving it the focus (the
      screen coming on under the lock screen), which Flutter does not call
      resumed. The log now says "app shown, but not in front" for that;
      confirm in a log from the phone.

## Later

- [ ] **P0172 on the Forester** (the reason for the app): seven drives,
      no code back, total trim about -3% warm and -5% below 40 °C. Still wanted: a drive
      from fully cold.
- [x] GPS keeps arriving with the screen off on Android: 308 fixes at
  a steady 5 s over the same drive.
- [ ] Linux, iOS and Windows targets. BLE works through the same plugin;
      classic Bluetooth is a serial port on Linux and unavailable on iOS.
- [ ] Manufacturer data on a 29-bit car, and the once-a-session scan
      there (it only walks 11-bit modules today).
- [ ] Makers' own code descriptions (Subaru, Ford, GM, Toyota, Honda)
      were written from memory, not checked against service manuals.
      Check any that turns up on a real car; other makers have none.
- [ ] The macOS zip from the release workflow has not been opened on a
      Mac yet.
