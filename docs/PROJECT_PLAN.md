# Diesel Heater iOS App — Project Plan

An iPhone app to monitor and control a Vevor (and compatible Chinese-made) diesel
air heater over Bluetooth Low Energy.

Status: Phase 0 done; Phase 1 in progress — draft spec in `protocol.md`, awaiting captures (`capture-guide.md`). Items marked **VERIFY** come from memory of
community reverse-engineering work and must be confirmed against a real heater
before code depends on them.

## 1. Goal and scope

**MVP (v1.0)** — replace the vendor app for day-to-day use:

- Discover and connect to the heater over BLE, reconnect automatically
- Power on / off
- Switch mode: fixed power level vs. thermostat (target temperature)
- Adjust level / target temperature
- Live status: run state, cabin temperature, case temperature, supply voltage,
  altitude, error code with plain-language meaning
- Units (°C / °F) and remembered heater(s)

**v1.1+ candidates** (not in MVP):

- Timers / scheduled start (constrained by iOS background limits — see Risks)
- Home Screen / Lock Screen widget, Live Activity while running
- Siri Shortcuts via App Intents ("turn on the heater")
- Run-time and fuel-use estimates, temperature / voltage history charts
- Multiple heaters, fuel-pump priming, advanced settings
- Apple Watch companion

**Out of scope:** remote control over the internet (needs extra hardware such as
an ESP32 bridge), Android, firmware modification.

## 2. Key technical facts

| Topic | Working assumption | Confidence |
|---|---|---|
| Transport | BLE GATT, UART-style service `0xFFE0` with one notify/write characteristic `0xFFE1` | **VERIFY** — newer controllers use a different service |
| Framing | Short binary frames with `0xAA 0x55` header, PIN (default 1234), command, argument, checksum | **VERIFY** |
| Variants | At least two controller generations; newer ones obfuscate (XOR) status frames and use a different header | **VERIFY** |
| Prior art | Open-source Home Assistant integrations and ESP32 bridges have documented the protocol | Search and cite in Phase 1 |
| Wi-Fi models | Some units are Tuya-based Wi-Fi instead of BLE — a completely different integration | Depends on your unit |
| Build tooling | App needs Xcode on a Mac; BLE does not work in the iOS Simulator, so a physical iPhone and heater are required | Certain |

## 3. Architecture

Swift 6, SwiftUI, iOS 17+ (allows Observation, App Intents, Live Activities).
No third-party dependencies planned.

```
App (SwiftUI views, navigation)
  └─ HeaterStore (@Observable state, commands, reconnect policy)
       └─ HeaterTransport protocol
            ├─ BLETransport      (CoreBluetooth: scan, connect, notify, write)
            └─ MockTransport     (scripted heater simulator for UI + tests)
       └─ HeaterProtocol (pure Swift package: frame encode/decode, checksum,
                          variant detection, error-code table)
```

- `HeaterProtocol` has no Apple-framework imports, so it builds and unit-tests on
  Linux CI and in this cloud environment.
- `MockTransport` lets all UI work proceed without a heater nearby.
- Protocol variants sit behind one decoder interface chosen at connect time.

## 4. Phases and activities

### Phase 0 — Setup and decisions (0.5 week)
- Create repository, Xcode project, Swift package layout, lint/format, CI
- Record the open decisions in section 6
- Identify the exact heater: model, controller/display type, vendor app it ships with

### Phase 1 — Protocol research and capture (1–2 weeks)
- Survey existing open-source implementations; log sources and licences
- Explore the heater with a generic BLE scanner app: services, characteristics, advertised name
- Capture traffic from the vendor app (Apple PacketLogger with the Bluetooth
  logging profile) for every action: on, off, level, temperature, mode, units
- Write `docs/protocol.md`: frame layouts, commands, status fields, checksums, variants
- Save captured frames as test fixtures
- **Exit:** every MVP command and status field is documented and backed by a capture

### Phase 2 — Protocol core (1 week)
- Implement encoder/decoder, checksum, variant detection, error-code table
- Unit tests driven by the Phase 1 fixtures, including malformed and partial frames
- **Exit:** 100% of fixtures round-trip; tests green on CI

### Phase 3 — BLE transport (1–2 weeks)
- Scan with service filter, connect, discover, subscribe, write with pacing
- Status polling loop, timeouts, automatic reconnect, Bluetooth-off and permission-denied handling
- Background mode (`bluetooth-central`) and state restoration
- **Exit:** 1-hour soak on real hardware with range-loss and power-cycle recovery

### Phase 4 — MVP UI (2 weeks)
- Onboarding and pairing, permission explanation
- Dashboard: state, temperatures, voltage, big on/off control, level / target control
- Error and disconnected states, settings (units, PIN, forget heater)
- Accessibility (Dynamic Type, VoiceOver), dark mode, glove-friendly targets
- **Exit:** all MVP flows usable against both MockTransport and the real heater

### Phase 5 — Safety and hardening (1 week)
- Confirmation before start; never send start without a fresh confirmed status
- Show command-not-acknowledged clearly; never display assumed state as real
- Low-voltage and fault alerts; honour the heater's cool-down (no forced power cut guidance)
- In-app safety notice (ventilation, CO alarm, unattended use)
- **Exit:** failure-mode test list passes (section 5)

### Phase 6 — Beta and release (1–2 weeks)
- Apple Developer Program enrolment, bundle ID, signing
- TestFlight build, feedback round with other heater owners if available
- App Store assets, privacy manifest (no data collected), Bluetooth usage string
- Review prep: demo video, since reviewers have no heater; avoid the vendor's
  name and logo in the app name and icon (describe as "compatible with")
- **Exit:** approved build, or TestFlight-only if staying personal

### Phase 7 — Post-MVP
- Prioritise v1.1 list from beta feedback; widget + App Intents are the cheapest wins

**Total to MVP:** roughly 7–10 weeks part-time, dominated by Phase 1 if your
controller variant is poorly documented.

## 5. Test strategy

- **Unit:** protocol package against captured fixtures (runs on Linux CI)
- **Integration:** HeaterStore against MockTransport scripts (startup sequence,
  fault mid-run, dropped link, slow acknowledgements)
- **Hardware-in-the-loop checklist** per release: cold start, shutdown and
  cool-down, mode switch, range loss and return, phone lock/background, heater
  power cycle, wrong PIN, low voltage, induced fault code
- **UI:** snapshot/preview coverage of every state, VoiceOver pass

## 6. Decisions

Settled (2026-12-26):

1. **Heater** — Vevor S5D225A, 12 V DC, Bluetooth, vendor app AirHeaterBLE.
   This puts it in the AA55 / AA66 protocol family; which of the four
   sub-variants (plain or XOR-encrypted) is settled by the first capture.
2. **Distribution** — personal use, native app built on the owner's Mac with a
   free Apple ID (builds expire after 7 days and are re-installed from Xcode).
   The paid membership (1-year builds, TestFlight) is deferred. A web app or
   Python app was considered and rejected: no background use, widgets or Siri.
   No App Store review work.
3. **Minimum iOS** — 17.
4. **Licence** — MIT. Anything borrowed from prior art
   must be licence-compatible.

Still open:

5. **Scheduled start** — acceptable to rely on the heater's own timer (if it has one) rather than the phone? iOS cannot reliably wake an app at a set time to send a BLE command.

## 6a. Prior art to study in Phase 1

Not yet read in detail; licences unchecked.

- `diesel-heater-ble` (PyPI) — Python protocol library covering Vevor, Hcalory,
  Sunster, HeaterCC. Lists AA55 (plain, 18–20 bytes), AA55 encrypted (48 bytes,
  XOR), AA66 (plain, 20 bytes), AA66 encrypted. Best single reference.
  https://pypi.org/project/diesel-heater-ble/
- `bderleta/vevor-ble-bridge` — MQTT bridge built on the AirHeaterBLE protocol.
  https://github.com/bderleta/vevor-ble-bridge
- `spin877/Bruciatore_BLE` — built by sniffing a Vevor all-in-one heater and
  the AirHeaterBLE app.
- `iotmaestro/vevor-heater-ble` — small Python API for BLE Vevor heaters.
  https://pypi.org/project/vevor-heater-ble/
- `mSoftMS/AirHeater-BLE` — ESPHome integration with a PROTOCOL.md (Hcalory
  focus; may not match this unit).
- Home Assistant forum thread on Vevor heater control:
  https://community.home-assistant.io/t/vevor-diesel-heater-control-development-in-progress/832159

## 7. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Controller uses an undocumented or encrypted protocol variant | Phase 1 overruns | Capture-first approach; variant abstraction; fall back to supporting one variant |
| Unit is Wi-Fi/Tuya rather than BLE | Different architecture | Confirm in Phase 0 before any code |
| iOS background limits block timers and long monitoring | Feature cut | Use heater-side timers; Live Activity; set expectations |
| App Store rejection (hardware not available to reviewer, trademark) | Release delay | Demo video, mock/demo mode, neutral naming |
| Safety: remote start of a combustion appliance | Harm, liability | Confirmations, honest state display, safety notice, no unattended automation in MVP |
| No Mac / device access in the cloud dev environment | UI and BLE cannot be built or run here | Protocol package developed and tested here; app built on your Mac |

## 8. What is needed from you

- A Mac with Xcode, an iPhone, and the heater powered on a bench or in the vehicle
- Answers to the open decisions in section 6
- Apple Developer Program membership if distributing beyond your own phone
