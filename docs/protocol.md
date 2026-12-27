# Heater BLE protocol — working spec (AirHeaterBLE family)

Status: **partly confirmed.** Sections 1–7 were derived by reading three
open-source implementations (see [References.md](References.md)). One reply
captured from our unit (Vevor S5D225A) on 2026-12-26 confirmed the transport,
the status-request command and the status variant: **D, XOR-encoded `AA 66`,
48 bytes**. Section 8 records that capture and what it does and does not
settle. Commands other than the status request are still unconfirmed.

Byte offsets are zero-based. `u16le` = unsigned 16-bit little-endian,
`i16` = signed 16-bit.

## 1. Transport

| Item | Value | Agreement |
|---|---|---|
| Service | `0000FFE0-0000-1000-8000-00805F9B34FB` | 1 source (bridge) |
| Characteristic | `0000FFE1-0000-1000-8000-00805F9B34FB` — write and notify on the same characteristic | 2 sources |
| Write type | with response | 2 sources |
| Pattern | request/response: write one 8-byte command, receive one status notification. No unsolicited status; the app polls with command 1 | 2 sources |
| Pairing | none at BLE level; a 4-digit PIN (default `1234`) travels inside every command | 3 sources |

## 2. Command frame (phone → heater), 8 bytes

All four status variants use the same unencrypted command frame.

| Offset | Field | Value |
|---|---|---|
| 0–1 | Header | `AA 55` |
| 2 | PIN high | `pin / 100` (1234 → `0C`) |
| 3 | PIN low | `pin % 100` (1234 → `22`) |
| 4 | Command | see table |
| 5 | Argument low byte | |
| 6 | Argument high byte | |
| 7 | Checksum | sum of bytes 2–6, mod 256 |

| Cmd | Meaning | Argument | Confidence |
|---|---|---|---|
| 1 | Request status | 0 | High (3 sources) |
| 2 | Set mode | 1 = power level, 2 = thermostat | High (3 sources) |
| 3 | Power | 1 = on, 0 = off | High (3 sources) |
| 4 | Set target | level 1–10 or temperature 8–36 °C, interpreted by current mode | High (2 sources) |
| 5 | Set level | level | Low — defined for other controller families; unclear for ours |
| 10, 15, 19, … | Settings (units, offsets, timer, etc.) | varies | Unknown — not needed for MVP |

Reference vectors (PIN 1234):

| Action | Bytes |
|---|---|
| Status | `AA 55 0C 22 01 00 00 2F` |
| Power on | `AA 55 0C 22 03 01 00 32` |
| Power off | `AA 55 0C 22 03 00 00 31` |
| Mode: level | `AA 55 0C 22 02 01 00 31` |
| Mode: thermostat | `AA 55 0C 22 02 02 00 32` |
| Target 25 | `AA 55 0C 22 04 19 00 4B` |

## 3. Status frame variants (heater → phone)

| Variant | Header | Length | Encoding |
|---|---|---|---|
| A — AA55 plain | `AA 55` | 18–20 | none |
| B — AA55 encrypted | `AA 55` after decoding | 48 | XOR |
| C — AA66 plain | `AA 66` | 20 | none |
| D — AA66 encrypted | `AA 66` after decoding | 48 | XOR |

**XOR encoding:** each byte `i` of the 48-byte frame is XORed with
`key[i % 8]`, where key = ASCII `password` (`70 61 73 73 77 6F 72 64`).
The operation is its own inverse.

**Variant detection (our inference, not read from a source):** if the
notification starts `AA 55` / `AA 66`, it is plain; otherwise, if it is 48
bytes and XOR-decoding yields one of those headers, it is the encrypted form.

## 4. Plain frames (variants A and C)

| Offset | Field | Encoding |
|---|---|---|
| 0–1 | Header | `AA 55` or `AA 66` |
| 2 | Echo of command number | one source |
| 3 | Running state | 0 = off, 1 = on (one source also lists 2 = error) |
| 4 | Error code (variant A) | section 6 |
| 5 | Running step | 0 standby, 1 self-test, 2 ignition, 3 running, 4 cooldown, 6 ventilation |
| 6–7 | Altitude | u16le, metres |
| 8 | Running mode | 0 = manual/off, 1 = level, 2 = thermostat |
| 9 | Target | level (mode 1) or temperature (mode 2) |
| 10 | Current level − 1 | modes 0 and 2: actual level = value + 1 |
| 11–12 | Supply voltage | u16le, tenths of a volt |
| 13–14 | Case temperature | i16 little-endian, °C |
| 15–16 | Cabin temperature | i16 little-endian, °C |
| 17 | Error code (variant C) | low 6 bits = code, top 2 bits = controller family |
| last | Checksum | sum of payload fields mod 256 (one source; exact span unconfirmed) |

## 5. Encrypted frames (variants B and D), after XOR decoding

Note the multi-byte fields switch to **big-endian** here.

| Offset | Field | Encoding |
|---|---|---|
| 3 | Running state | as above |
| 4 | Error code (variant B) | |
| 5 | Running step | as above |
| 6–7 | Altitude | u16 big-endian, tenths |
| 8 | Running mode | as above |
| 9 | Target temperature | °C, or °F when byte 27 = 1 (variant D) |
| 10 | Target level | 1–10, no +1 offset |
| 11–12 | Supply voltage | u16 big-endian, tenths of a volt |
| 13–14 | Case temperature | i16 big-endian, °C |
| 19–20 | Heater clock | minutes since midnight, big-endian |
| 21–22 | Timer start | minutes since midnight |
| 23–24 | Timer duration | minutes; `FFFF` = no limit |
| 25 | Timer enabled | 0/1; `FF` = unsupported |
| 26 | Language | `FF` = unsupported |
| 27 | Temperature unit | 0 = °C, 1 = °F |
| 28 | Tank volume | |
| 29 | Pump type / RF remote | 20 = remote off, 21 = remote on |
| 30 | Altitude unit | 0/1 |
| 31 | Auto start/stop | 0/1; `FF` = unsupported |
| 32–33 | Cabin temperature | i16 big-endian, tenths of °C |
| 34 | Temperature offset | signed |
| 35 | Error code (variant D) | low 6 bits + family in top 2 bits |
| 36 | Backlight | `FF` = unsupported |
| 37 | CO sensor present | 1 = yes |
| 38–39 | CO level | ppm, big-endian |
| 40–43 | Part number | u32 little-endian |
| 44 | Mainboard version | 6 = five-level board |

The heater-side timer (bytes 21–25) is relevant to the scheduled-start
decision: if our unit reports it as supported, scheduling can live on the
heater rather than the phone.

## 6. Error codes

Sources disagree, and the mapping depends on variant.

| Code | Variant A/B (2 sources) | Variant C per bridge | Third source (variant A) |
|---|---|---|---|
| 0 | No fault | No fault | No error |
| 1 | Startup failure | Supply voltage overrun | Under-voltage |
| 2 | Lack of fuel | — | Over-voltage |
| 3 | Supply voltage overrun | Ignition unit fault | Ignition coil failure |
| 4 | Outlet sensor fault | Pulse pump fault | Fuel pump failure |
| 5 | Inlet sensor fault | Overheating | High temperature |
| 6 | Pulse pump fault | Fan fault | Fan failure |
| 7 | Fan fault | — | Cable damage |
| 8 | Ignition unit fault | Lack of fuel | Combustion failure |
| 9 | Overheating | Overheat sensor fault | Sensor failure |
| 10 | Overheat sensor fault | Startup failure | Ignition failure |

**Settled by the manual (section 9):** our controller uses the "Variant C per
bridge" column. The manual's table: E-01 abnormal voltage (outside 9–18 V),
E-03 ignition plug, E-04 oil pump, E-05 high temperature protection, E-06 fan,
E-08 flame out for lack of oil, E-09 overheat protection sensor, E-10 secondary
startup failed. It lists no E-02 or E-07. The app shows the code with this
meaning. Where the code sits in the status frame (byte 35) is still unchecked,
because no fault has been captured.

## 7. To confirm by capture on the S5D225A

Items 1 and 2 are settled (section 8). Item 3 is half settled: PIN 1234
works. The rest are open.

1. Advertised name, service and characteristic UUIDs
2. Which status variant (A–D) the unit sends
3. Whether the PIN is 1234 and what a wrong PIN produces
4. Command 4 behaviour in each mode, and valid ranges
5. Status checksum span
6. Error-code mapping (compare one induced fault with the display)
7. Whether timer and settings fields are populated (encrypted variants)
8. Polling interval the vendor app uses
9. ~~Altitude units~~ Settled: tenths of a metre (section 8).
   Original note: Altitude units. The S5D225A has automatic altitude compensation (owner,
   2026-12-26), so the field should hold a live reading: compare it with the
   known elevation to tell metres from tenths

## 8. Capture of 2026-12-26 (Step 1 of the capture guide)

Taken with a generic BLE scanner app; the heater was running at the time.

**Device.** Advertised name `BYD-546C507CE2C1`. Service `FFE0` holds `FFE1`
(read, write, notify), `FFE2` (read), `FFE3` (write) and `FFE4` (notify). The
screenshot ends there, so further characteristics are possible. Only `FFE1`
was used.

**Exchange.** Writing `AA 55 0C 22 01 00 00 2F` to `FFE1` with notifications
on produced one 48-byte notification. So PIN 1234 is accepted, and the reply
arrived whole in one notification.

Reply as received:

```
DA 07 72 72 77 6C 2C 7E  71 23 70 73 F7 6F F5 64
65 61 72 76 79 6E 38 64  70 61 70 72 62 7A 8D 64
70 0F 73 73 A7 6F 72 64  71 69 55 62 77 6B 72 64
```

After XOR with `password`:

```
AA 66 01 01 00 03 5E 1A  01 42 03 00 80 00 87 00
15 00 01 05 0E 01 4A 00  00 00 03 01 15 15 FF 00
00 6E 00 00 D0 00 00 00  01 08 26 11 00 04 00 00
```

| Offset | Bytes | Reading per section 5 | Standing |
|---|---|---|---|
| 0–1 | `AA 66` | Variant D | Confirmed |
| 2 | `01` | Echo of command 1 | Consistent |
| 3 | `01` | On | Confirmed (owner: heater was running) |
| 5 | `03` | Running | Confirmed |
| 6–7 | `5E 1A` | Altitude 2409.0 m | Confirmed: owner's elevation is about 7,900 ft (2,408 m). Big-endian, tenths of a metre |
| 8 | `01` | Level mode | Confirmed |
| 9 | `42` | Target 66 | In °F, since byte 27 = 1. Owner recalls a setting of 66 or 67 |
| 10 | `03` | Level 3 | Confirmed |
| 11–12 | `00 80` | 12.8 V | Plausible |
| 13–14 | `00 87` | Case 135 | **Unit unchecked** (°C assumed) |
| 19–20 | `05 0E` | Heater clock 21:34 | Capture was at 11:52, so the clock is unset or this is not a clock |
| 21–22 | `01 4A` | Timer start 05:30 | Unchecked |
| 25 | `00` | Timer off | Unchecked |
| 27 | `01` | °F | Consistent with target 66 |
| 32–33 | `00 6E` | Cabin 11.0 °C | Confirmed: 52 °F, and the owner puts the van at about 52 °F. Tenths of °C even though the heater is set to °F |
| 35 | `00` | No fault | Consistent |
| 47 | `00` | — | No checksum found: neither the sum of bytes 0–46 (`FD`) nor of 2–46 (`ED`) appears |

Consequences for the app: targets are read and sent in the heater's unit
(°F here). The °F range 46–97 is the °C range converted, not confirmed.

## 9. Manual and controller (owner, 2026-12-26)

The controller is the four-button Bluetooth version (up, down, M, power).
Source: the Vevor manual for controllers XMZ-D1 and XMZ-D2 (manual link on the
product's vevor.com page), plus what the owner confirmed on the device.

**Engineering mode.** Hold up and down for 3 s while the heater is on; up and
down step through the items. Expected status-frame field for each:

| Item | Shows | Status frame (variant D) |
|---|---|---|
| 001 | Main board version | byte 44 per the draft spec, but ours is `00` and byte 45 is `04`: compare |
| 002 | Fault code | byte 35 |
| 003 | Shell temperature | bytes 13–14 (unit to compare) |
| 004 | Supply voltage | bytes 11–12 |
| 005 | Operating gear | byte 10 |
| 006 | Cab temperature | bytes 32–33 |
| 007 | Altitude | bytes 6–7 |
| 010 | Bluetooth matching (shows the PIN; `SUC` once a new one is accepted) | — |

Items 008 and 009 are skipped on this firmware.

**Settings on the controller**, with the status byte each should appear in:

| Setting | Status frame |
|---|---|
| Clock | 19–20 |
| Timer start time | 21–22 |
| Timer run duration (0.5 h steps) | 23–24 |
| `t-on` timer on/off | 25 |
| Temperature offset, °C | 34 |
| `b-on` Bluetooth on/off | unknown |
| `r-on` remote on/off | 29 (`15` = 21 = on, per the draft spec) |
| `AUoF`/`AUoN` automatic stop and restart, like a house thermostat | 31 |
| °F or °C | 27 |

None of these mappings has been checked by changing a setting and reading the
frame again. The commands that change them are unknown.

**Other facts from the manual.** The display shows the clock by default.
Gears run 1–10; target temperature 8–36 °C. Language (byte 26) cycles
English, German, Russian, voice off. The Bluetooth name is `BYD` plus the
address, which matches section 8. The PIN is a 4-digit password set from the
vendor app and confirmed on the controller under item 010.
