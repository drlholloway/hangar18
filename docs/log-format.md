# Session log format

One connection to an adapter is one session, and one file:
`obd_YYYYMMDD_HHMMSS.obd.jsonl`, named for the local time it started. The
file is [JSON Lines](https://jsonlines.org): one JSON object per line,
appended as things happen and flushed every second, so a log from an app
that was killed is complete up to its last second (a cut-off final line is
skipped by the reader).

Every record has `t` (its type) and, except the header, `ms`: milliseconds
since the session started. Format version 1. Readers must skip record types
and keys they do not know; new ones are added without a version bump.

## Records

`header` — always first.

```json
{"t":"header","format":1,"app":"obd2tech 0.1.0","platform":"android",
 "started":"2026-12-07T02:09:38.753Z","utc_offset_min":-360,
 "adapter":{"name":"OBDII","id":"00:1D:A5:68:98:8B","kind":"classic"}}
```

`started` is UTC; `utc_offset_min` recovers local time. `kind` is `ble`,
`classic`, `serial` or `demo`.

`q` — one command sent to the adapter and its reply. Everything is here,
including adapter setup (`ATZ`, `ATE0`...).

```json
{"t":"q","ms":4210,"tx":"010C","rx":["7E804410C1AF8"],"dur":38,"d":{"rpm":1726.0}}
{"t":"q","ms":4250,"tx":"015C","rx":[],"dur":204,"err":"NO DATA"}
```

- `tx`: the command, uppercase, no spaces.
- `rx`: the reply lines exactly as the adapter printed them (echo, blank
  lines and the prompt removed). With headers on (`info` key `headers`),
  each line starts with the responding ECU: `7E8` is the engine controller
  on 11-bit CAN, then a length byte, then the data.
- `dur`: milliseconds from sending to the prompt.
- `err`: present when the adapter reported a condition (`NO DATA`,
  `UNABLE TO CONNECT`, `CAN ERROR`...) or the app gave up (`timeout`).
- `d`: decoded values by signal key, when the app could decode the reply.
  Numbers, booleans or text. A convenience: `rx` is the record.

`info` — a fact learned during the session.

```json
{"t":"info","ms":180,"key":"vin","value":"1HGCM82633A004352"}
```

`car` is the name the user gave this car in the app's garage (since
0.2.0; older logs lack it).

Keys so far: `car`, `elm_version`, `adapter_description`, `headers` (bool),
`protocol`, `protocol_number` (the ELM protocol digit; 6 to 9 are CAN),
`ecus` (list), `supported_pids` (list of hex PIDs), `vin`.

`signals` — what the keys in `d` mean for this car: label, unit, and the
request that produces each.

```json
{"t":"signals","ms":170,"defs":{"rpm":{"label":"Engine speed","unit":"rpm","src":"010C"}}}
```

`dtc` — trouble codes as read at that moment, by ECU. `kind` is `stored`
(confirmed, service 03), `pending` (service 07) or `permanent` (service
0A). An ECU with an empty list answered "none". Written at the start and
again whenever the set changes (the app re-reads stored and pending codes
every minute).

```json
{"t":"dtc","ms":300,"kind":"stored","codes":{"7E8":["P0171"],"7E9":[]}}
```

`freeze` — the freeze frame: the engine's values at the moment `dtc` set.

```json
{"t":"freeze","ms":900,"dtc":"P0171","d":{"rpm":3375.0,"coolant_c":91,"ltft_b1":14.8}}
```

`gps` — a position fix from the phone or laptop's own GPS receiver, only
when the user turned "Record GPS position" on. Degrees WGS 84, altitude in
meters, speed in km/h, `acc_m` the estimated horizontal error, `heading`
degrees clockwise from north. Everything but `lat` and `lon` may be absent.
Speed and altitude also count as the signals `gps_speed_kmh` and
`gps_alt_m`.

```json
{"t":"gps","ms":41200,"lat":30.2672,"lon":-97.7431,"alt_m":149.0,"speed_kmh":52.5,"acc_m":4.0,"heading":90.0}
```

`note` — a mark the driver added. If they took a while to describe it, the
text says when they pressed the button.

```json
{"t":"note","ms":65400,"text":"Stumble"}
```

`event` — something the app did or noticed: `logging live data`, `the car
stopped answering`, `new pending code: P0301`, `stopped asking for PID 5C:
no reply three times`.

Clearing codes shows as the events `clearing codes at the user's request`
and `codes cleared` (or `codes not cleared: ...`), a `q` with `tx` `04`,
and fresh `dtc` records after it.

`end` — last line of a session that was closed properly, with the reason
(`disconnected by user`, `Bluetooth connection lost`...). No `end` means
the app was killed or is still recording.

## Signals and units

Values are stored in the units SAE J1979 defines, whatever the app shows on
screen: km/h, °C, kPa, g/s, %, V. Keys are stable across versions. The
common ones:

| key | unit | meaning |
| --- | --- | --- |
| `rpm` | rpm | engine speed |
| `speed_kmh` | km/h | vehicle speed |
| `coolant_c`, `intake_c`, `oil_c`, `ambient_c` | °C | temperatures |
| `load_pct`, `throttle_pct` | % | calculated load, throttle position |
| `map_kpa`, `baro_kpa` | kPa | manifold and barometric pressure (absolute) |
| `maf_gs` | g/s | mass air flow |
| `stft_b1`, `ltft_b1`, `stft_b2`, `ltft_b2` | % | fuel trims; positive adds fuel |
| `timing_deg` | ° | ignition advance before TDC |
| `o2_b1s1_v`, `o2_b1s1_trim` | V, % | narrow-band oxygen sensor, bank 1 sensor 1 |
| `wb_b1s1_lambda` | λ | wide-band sensor |
| `lambda_cmd` | λ | commanded equivalence ratio |
| `fuel_system_1` | text | open / closed loop state |
| `mil`, `dtc_count`, `monitors_incomplete` | | check engine light, readiness |
| `module_v` | V | system voltage as the engine controller sees it |
| `adapter_v` | V | voltage at the diagnostic connector, measured by the adapter (`ATRV`); works with the ignition off |

| `gps_speed_kmh`, `gps_alt_m` | km/h, m | from `gps` records, not the car |

The full table is `packages/obd2_protocol/lib/src/pids.dart`.

Manufacturer-specific signals have whatever keys the user's definitions
give them. Their `signals` entry has a `src` like `221940@7E1`: UDS
identifier 1940 read from the module at 7E1. In the log each read is an
`ATSH7E1`, the `221940` query carrying the value, and an `ATSH7DF` back to
the standard address. On a car with 29-bit identifiers the `src` reads
`221940@18DA10F1` and the addressing is `ATCP18`, `ATSHDA10F1`, then
`ATCP18`, `ATSHDB33F1` to go back.

A definition with named values (a switch, a mode) logs text: the name, or
`unknown (5)` for a raw value that has none.

With "List what the car offers" on, the start of the session also has
`info` records `extended_dids_7E0` and `extended_dids_7E1` (the identifiers
each module announced, as hex) and one `22xxxx` query for each, whether or
not anything knows how to decode it.

## Sampling

Replies come one at a time, so signals are not sampled together: each `q`
carries its own `ms`. Fast signals (rpm, speed, throttle, load, manifold
pressure, air flow, timing, short-term trims, upstream oxygen sensors) are
asked every cycle; slow ones (temperatures, levels, long-term trims,
voltages) one per cycle in rotation. Expect 1 to 10 samples a second per
fast signal depending on the adapter. With "Several values per request" on, a `q` can ask for up to six PIDs
(`tx` `010C0D0411`) and its `d` carries all of their values with one `ms`.
Every supported PID, known to the
decoders or not, is read once at the start, so the raw bytes of unknown
ones are in the log.
