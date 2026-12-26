# Heater BLE protocol — working spec (AirHeaterBLE family)

Status: **draft from prior art, not yet confirmed on the target heater**
(Vevor S5D225A). Everything here was derived by reading three open-source
implementations (see [References.md](References.md)); none of it has been
checked against a capture from our unit. Section 7 lists what the first
capture must settle.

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

Until confirmed, the app should show the raw code (as the heater's own
display does, `E-0x`) alongside any text.

## 7. To confirm by capture on the S5D225A

1. Advertised name, service and characteristic UUIDs
2. Which status variant (A–D) the unit sends
3. Whether the PIN is 1234 and what a wrong PIN produces
4. Command 4 behaviour in each mode, and valid ranges
5. Status checksum span
6. Error-code mapping (compare one induced fault with the display)
7. Whether timer and settings fields are populated (encrypted variants)
8. Polling interval the vendor app uses
9. Altitude units. The S5D225A has automatic altitude compensation (owner,
   2026-12-26), so the field should hold a live reading: compare it with the
   known elevation to tell metres from tenths
