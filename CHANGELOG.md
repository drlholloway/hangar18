# Changelog

## 0.2.7 - 2026-12-17

- "List what the car offers" no longer holds up recording. The list is
  now read a few requests at a time alongside live data, which starts as
  soon as the car answers; before, a Forester's first minute went
  unrecorded. Live data is slower until the list is through, and the log
  says "manufacturer data: scan finished" when it is.
- `obd2 summarize`: the longest gap between good replies now counts every
  reply the car gave, not only the ones the app could decode, so reading
  the manufacturer list no longer shows up as a gap.
- Android: the app's data is no longer included in Android's automatic
  backup, so saved cars and logs are not uploaded to a Google account. A
  new phone starts with an empty garage; copy logs across yourself.

## 0.2.6 - 2026-12-12

- Forester: a second definitions set, "Forester, with unidentified
  readings" (Settings → Manufacturer data), adds the 107 readings the car
  lists that the app cannot name yet, recorded as raw numbers. Use it for
  a drive or two so they can be worked out, then go back to the usual
  set: while it is on, slow signals such as coolant temperature arrive
  about once a minute instead of every fifteen seconds.
- Code descriptions for Ford, GM, Toyota and Honda's own most common
  codes, chosen by the VIN, and for Subaru's brake, stability control and
  EyeSight network codes.
- The log now says when the app was shown without coming to the front
  (the screen lighting up under the lock screen, for example). Before,
  that left two "app in the background" lines in a row.

## 0.2.5 - 2026-12-11

- Forester: CVT fluid temperature is back, read from the identifier the
  car's transmission computer lists (10D2). It has not yet been watched
  through a warm-up, so check it against a cold start. Alternator duty is
  removed; it never moved.
- A car that was set up from the app's defaults now gets updated
  definitions when a release improves them. Definitions you wrote
  yourself are still left alone.

## 0.2.4 - 2026-12-08

- **Android: this release is signed with a new, permanent key.** Earlier
  copies cannot be updated in place: copy your logs off the phone
  (Settings → Logs → copy all to Documents), uninstall, then install this
  one. Later releases update normally.
- Sessions list shows which car each log is from, and can be narrowed to
  one car when there is more than one.
- Subaru's own trouble codes (P1xxx) are described when the VIN says the
  car is a Subaru.
- "Several values per request" is now on for new cars. It still falls
  back by itself on a car that does not answer grouped requests. Cars
  already in the garage keep what they had.
- "Keep the screen on while connected" is now off on a new install:
  recording with the screen off is confirmed on Android.
- An adapter that shows up on both kinds of Bluetooth lists its Classic
  entry first; the other entry says to try Classic first.
- Releases are built by GitHub: the Android APK and, new, a macOS zip.

## 0.2.3 - 2026-12-08

- The log now notes when the app goes to the background and comes back,
  and if Android's background service could not be started, so a session
  that stops early shows what the app was doing at the time.

## 0.2.2 - 2026-12-07

- Cars the app knows get their defaults on their own. The first time a
  2014 Subaru Forester 2.5 connects (recognized by its VIN), its garage
  entry is given the Forester manufacturer data and grouped requests, and
  a name if it was still "My car". Your own definitions are left alone,
  and anything you change afterwards stays changed.
- Forester definitions: CVT fluid temperature removed (the car's
  transmission computer refuses that identifier); alternator duty marked
  unconfirmed. The other ten values were confirmed to answer on the car.

## 0.2.1 - 2026-12-07

- Fixed: when two of the car's computers answer the same request, the
  engine's answer is used whichever arrived first. On the Forester the
  "monitors not ready" state flickered because the transmission sometimes
  answered first. `obd2 redecode` corrects old logs.

## 0.2.0 - 2026-12-07

The first public release, under AGPL-3.0-only.

- First version: connect to an ELM327 adapter over Bluetooth LE, classic
  Bluetooth (Android) or a serial port (macOS), record the whole session to
  a JSON Lines log, show live values, trouble codes and the freeze frame,
  mark moments while driving, and browse, summarize, share and export saved
  sessions.
- `obd2` command-line tool: summarize, csv, redecode, ports, log.
- Demo car for trying the app without an adapter.
- Live chart: the Live tab switches between gauges and a chart of chosen
  signals against time, each in its own lane, with your marks drawn in.
  Tap a gauge to add it to the chart; touch the chart to read values at a
  moment.
- Session chart: the same view for a saved session, with a range slider to
  zoom in on a stretch of the drive.
- Signals to record (Settings): turn individual parameters off, or record
  only the fast ones, so a slow adapter samples what matters more often.
  Applies at once, even mid-session.
- Android: a foreground service keeps recording when the screen is off or
  another app is in front (not yet confirmed on a device).
- Clear codes (Vehicle screen): erases the car's stored and pending codes
  after a dialog that spells out what else goes (freeze frame, readiness
  monitors). The log keeps what was read before and after.
- Record GPS position (Settings, off by default): position, GPS speed and
  altitude in the log, the chart and the CSV.
- Manufacturer data (Settings): paste definitions for values beyond the
  standard set (UDS service 22, read-only); they are recorded and charted
  like any other signal.
- Several values per request (Settings → Signals to record, off by
  default): up to six fast signals in one request on CAN cars, falling back
  on its own where the car does not allow it.
- Definitions for the 2014 Subaru Forester 2.5 (Manufacturer data → "2014
  Forester 2.5"): CVT fluid temperature, learned ignition timing, injector
  pulse width, pedal, cam advance, battery current and more. Not yet
  checked on the car.
- "List what the car offers" (Manufacturer data): at the start of a
  session, reads every manufacturer value the engine and transmission
  computers announce into the log.
- Session summary: fuel trims split by what the engine was doing (open
  loop, warming up, idle, cruise, high load), to show where a rich or lean
  fault lives.
- Garage (Settings): save several cars. Each keeps its own signals to
  record, request grouping, manufacturer data and chart. Connecting picks
  the car whose VIN matches, and a new car's VIN is filled in the first
  time it is connected. The settings you already had become the first car.
  The log records the car's name.
- Chart: two signals can share a lane, each on its own scale (the layers
  button in the signal picker); the fuel system's open or closed loop
  state, and any text manufacturer values, run as a colored strip along the
  top; in a saved session, pinch to zoom and slide two fingers to pan.
- Route (session view, when GPS was recorded): the shape of the drive
  colored by a signal you choose, with a scale bar. No map is downloaded.
- Trouble codes are described: about 600 generic codes in plain language,
  on the Vehicle screen, in the session view and in the summary.
- Manufacturer data: load the definitions from a file; a value can be a
  named switch or mode (`bit` or `mask` with `values`); modules on cars
  with 29-bit CAN addresses can be asked (`"header": "18DA10F1"`).
- Getting logs off the phone: on Android, "Copy logs to
  Documents/Hangar18" puts each finished log in the shared Documents
  folder; on the Mac, choose a folder to bring new logs in from. `just
  pull-logs` copies them over a USB cable. Not yet tried on a phone.
- Named Hangar 18, with an icon: a steel probe in front of a lit hangar.
