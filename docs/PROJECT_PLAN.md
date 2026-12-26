# Diesel Heater iOS App — Project Plan

An iPhone app to monitor and control a Vevor (and compatible Chinese-made) diesel
air heater over Bluetooth Low Energy.

Status: everything that does not depend on the heater is built and tested
against a simulated heater (see "Built so far" below). Phase 1 is still waiting
on captures (`capture-guide.md`); the next action is Step 1 of the capture
guide, which settles the protocol variant. Items marked **VERIFY** come from
prior art and must be confirmed against the real heater before code depends on
them.

### Built so far (2026-12-26)

| Piece | State |
|---|---|
| Command encoder, XOR step, notification reassembly | Done, unit-tested. Command frames match the six reference vectors in `protocol.md` |
| Status decoder | **Matches the heater's layout** as of the 2026-12-26 capture: `EncodedAA66Codec` decodes the XOR-encoded 48-byte `AA 66` frame, tested against the captured reply. Field units for altitude, case and cabin temperature are still unchecked (`protocol.md` §8). The draft `AA 55` decoder is kept only as a fallback |
| Simulated heater and `MockTransport` | Done. Behaviour is a guess where the spec is silent (for example, a wrong PIN gets no reply) |
| `HeaterStore` (polling, timeouts, reconnect, safety rules) | Done, tested against the simulated heater |
| `BLETransport` and device scanner | Written and compiling; **never run against a heater** |
| App screens (pairing, dashboard, settings) and Xcode project | Done. Run in the iPhone simulator in demo mode: start, mode switch, target change and fault display checked by hand |
| Error-code meanings | Not built. The app shows the raw code (`E-03`) only |
| Remote monitoring: relay server, bridge, remote screen | Done. Tested end to end with two simulators and a relay on the same Mac: status, remote target change, remote stop, loss of contact, and the heater-not-responding warning with its notification. **Not yet run over the internet or on real phones** |

Not yet done from later phases: install on a real iPhone with the free Apple
ID, any test with real Bluetooth, VoiceOver and Dynamic Type passes, app icon.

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
- Home Screen / Lock Screen widget, Live Activity while running (both depend
  on background updates and free-provisioning limits — see Risks)
- Siri Shortcuts via App Intents ("turn on the heater")
- Run-time and fuel-use estimates, temperature / voltage history charts
- Multiple heaters, fuel-pump priming, advanced settings
- Apple Watch companion

**Remote monitoring** (added 2026-12-26, see decision 6): a second iPhone
watches the heater over the internet through a self-run relay, using the first
iPhone, left at the heater, as the bridge. The remote phone can stop the heater
and change its target. It cannot start it.

**Out of scope:** remote start, Android, firmware modification, a dedicated
hardware bridge (an ESP32 would do the bridge's job more reliably than a phone;
not planned for now).

## 2. Key technical facts

| Topic | Working assumption | Confidence |
|---|---|---|
| Transport | BLE GATT, UART-style service `0xFFE0` with one notify/write characteristic `0xFFE1` | **VERIFY** — newer controllers use a different service |
| Framing | Short binary frames with `0xAA 0x55` header, PIN (default 1234), command, argument, checksum | **VERIFY** |
| Variants | Four status layouts (AA55 / AA66, each plain or XOR-encoded); see `protocol.md` | **Confirmed 2026-12-26:** this unit sends XOR-encoded AA66 |
| Status delivery | Request/response only: the heater sends status when polled, nothing unsolicited | **VERIFY** — decides whether any background monitoring is possible |
| Notification size | A 48-byte encoded status frame may arrive split across several notifications if the heater's BLE module uses the minimum packet size | **VERIFY** — decoder reassembles either way |
| Write type | Write with response | **VERIFY** — FFE1-style modules often use write without response |
| Prior art | Open-source Home Assistant integrations and ESP32 bridges have documented the protocol | Surveyed; see `References.md` |
| Wi-Fi models | Some units are Tuya-based Wi-Fi instead of BLE — a completely different integration | Not this unit (Bluetooth, per decision 1) |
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
       └─ HeaterProtocol (pure Swift package: command encode, notification
                          reassembly, status decode, checksum, error-code table)
```

- `HeaterProtocol` has no Apple-framework imports, so it builds and unit-tests
  with `swift test` on the Mac and on Linux CI.
- `MockTransport` lets all UI work proceed without a heater nearby.
- Only the status variant this heater sends is implemented. The decoder sits
  behind one interface so another variant can be added later, but none is built
  speculatively.
- Notifications pass through a reassembly buffer before decoding, so a status
  frame split across several notifications is handled the same as a whole one.
- `HeaterStore` owns two safety invariants from the start: it never sends a
  start command without a fresh confirmed status, and it never presents an
  assumed state as the heater's real state.

## 4. Phases and activities

### Phase 0 — Setup and decisions (done)
- Repository, Swift package layout, CI
- Decisions recorded in section 6; heater identified
- Deferred: the Xcode app project moves to Phase 3, when there is app code to
  put in it. Lint/format tooling is dropped until the codebase is large enough
  to need it.

### Phase 1 — Protocol research and capture (1–2 weeks)
- Done: survey of open-source implementations, sources and licences logged
  (`References.md`); draft `docs/protocol.md`
- **Next:** capture guide Step 1 — scanner app, one status request, note the
  reply. Settles the variant and unblocks the status decoder.
- Capture traffic from the vendor app (Apple PacketLogger with the Bluetooth
  logging profile) for every action: on, off, level, temperature, mode, units
- From the captures, also settle: whether the heater ever sends status
  unprompted, whether status frames arrive whole or split, write type, altitude
  units, which fields the shorter plain frames omit, and whether the heater-side
  timer fields are populated (answers open decision 5)
- Update `docs/protocol.md` with confirmed values
- Save test fixtures as extracted heater frames only. Raw PacketLogger traces
  record all Bluetooth traffic on the phone and stay out of the repository.
- **Exit:** every MVP command and status field is documented and backed by a capture

### Phase 2 — Protocol core (1 week)
- **2a, can start before the capture:** command encoder (checked against the
  reference vectors in `protocol.md`), XOR step, notification reassembly buffer
- **2b, after the variant is known:** status decoder for this heater's variant
  only, error-code table
- Unit tests driven by the Phase 1 fixtures, including malformed, partial and
  split frames
- **Exit:** 100% of fixtures round-trip; tests green on CI

### Phase 3 — BLE transport (1–2 weeks)
- Create the Xcode app project; confirm it installs on the iPhone with the free
  Apple ID
- Scan with service filter, connect, discover, subscribe, write with pacing
- Status polling loop, timeouts, automatic reconnect, Bluetooth-off and permission-denied handling
- `HeaterStore` with the two safety invariants from section 3, tested against
  MockTransport
- Foreground operation only for the MVP. Background mode and state restoration
  are attempted only if Phase 1 shows the heater sends status unprompted.
- **Exit:** 1-hour foreground soak on real hardware with range-loss and power-cycle recovery

### Phase 4 — MVP UI (2 weeks)
- Onboarding and pairing, permission explanation
- Dashboard: state, temperatures, voltage, big on/off control, level / target control
- Error and disconnected states, settings (units, PIN, forget heater)
- Accessibility (Dynamic Type, VoiceOver), dark mode, glove-friendly targets
- **Exit:** all MVP flows usable against both MockTransport and the real heater

### Phase 5 — Safety and hardening (1 week)
- Confirmation before start
- Show command-not-acknowledged clearly in the UI
- Low-voltage and fault alerts; honour the heater's cool-down (no forced power cut guidance)
- In-app safety notice (ventilation, CO alarm, unattended use)
- **Exit:** failure-mode test list passes (section 5)

### Phase 6 — Personal release (a few days)
- Bluetooth usage string, app icon, release-configuration build installed from Xcode
- Run the hardware-in-the-loop checklist (section 5)
- Note the 7-day re-install routine in the README
- **Exit:** app in daily use on the owner's iPhone in place of the vendor app

TestFlight and App Store distribution are not planned. If that changes, it
needs the paid Developer Program, review prep (demo video, mock mode, neutral
naming) and a privacy manifest.

### Phase 7 — Post-MVP
- Prioritise the v1.1 list from daily use. App Intents (Siri) is the cheapest
  win; widget and Live Activity depend on the background and provisioning
  findings.

**Total to MVP:** roughly 5–8 weeks part-time. The estimate is rough; Phase 1
is short if the Step 1 reply matches the draft spec and longest if it does not.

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
   No App Store review work. **VERIFY** in Phase 3 that a free Apple ID allows
   the capabilities those features need (a widget shares data through an App
   Group); the native choice still stands for Bluetooth access alone.
3. **Minimum iOS** — 17.
4. **Licence** — MIT. Anything borrowed from prior art
   must be licence-compatible.

6. **Remote monitoring** — through a relay the owner runs (`relay/`), with a
   second iPhone as the bridge at the heater. No paid Apple membership, so no
   iCloud or push: the remote phone shows status only while its app is open,
   and there are no alerts. Rules:
   - The remote phone may stop the heater and change the target. It may not
     start it. The relay message format has no start request, and the bridge
     acts only on the two permitted requests.
   - Messages are encrypted and authenticated between the phones
     (ChaCha20-Poly1305, key carried in the sharing link). The relay cannot
     read or forge them.
   - The bridge refuses requests more than 60 seconds old and repeats of one
     it has seen.
   - The remote phone treats status as current for 20 seconds after a report.
     After that it shows the state as unknown and sends nothing.
   - **Heater-not-responding warning** (added 2026-12-26). If the heater has
     not answered the phone beside it for a set time (Settings on that phone:
     never, or 1 to 30 minutes; default 2), that phone sends a warning to the
     remote phone, which shows a banner and posts a notification. The warning
     clears when the heater answers again. The notification is local, so it
     only appears while the remote phone's app is running; nothing reaches a
     phone whose app iOS has suspended.
   - This warning cannot cover the bridge phone itself going silent (no
     signal, no power, app closed), since then nothing can be sent. The remote
     phone shows that case on screen but does not post a notification for it.

Still open:

5. **Scheduled start** — acceptable to rely on the heater's own timer (if it has one) rather than the phone? iOS cannot reliably wake an app at a set time to send a BLE command. Decide after the Phase 1 capture shows whether this heater reports its timer fields.

## 6a. Prior art

The first, second and fourth entries have been read and their licences checked;
see `References.md`. The others are not yet read.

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
| Heater does not match the draft spec (unknown variant, different service) | Phase 1 overruns | Capture-first approach; Step 1 of the capture guide before any decoder code |
| Status is polling-only, so a backgrounded app receives nothing and iOS suspends it | No background monitoring, fault alerts or live-updating Live Activity | Check for unsolicited status in Phase 1; MVP is foreground-only; use heater-side timers for scheduling |
| Status frames arrive split across notifications | Decoder misreads or drops frames | Reassembly buffer in `HeaterProtocol`, built and tested in Phase 2a |
| Free Apple ID does not allow a capability a v1.1 feature needs | Widget or similar cut, or paid membership needed | Verify in Phase 3 before planning v1.1; MVP needs only Bluetooth |
| Free-provisioned build expires after 7 days | App stops opening until re-installed | Re-install from Xcode weekly; paid membership if this becomes a nuisance |
| Raw Bluetooth traces contain traffic from other devices | Private data published with the repository | Commit extracted heater frames only; keep raw traces local |
| Bridge phone stops reporting (app closed, iOS update, 7-day build expiry, cold, no signal) | Remote phone loses sight of the heater while it may be running | Remote phone says contact is lost within 20 seconds rather than showing old status; no alert is possible without push, so the owner has to look |
| Sharing link leaks | Someone else can watch the heater, stop it and change its target | Link is sent directly between the phones; stop and restart sharing to invalidate it; start is impossible remotely regardless |
| Relay unreachable or compromised | No remote view; or an attacker holds the traffic | Both phones show the relay error; traffic is encrypted and authenticated end to end, old or repeated requests are refused |
| Safety: remote start of a combustion appliance | Harm, liability | Safety invariants in `HeaterStore`, confirmations, honest state display, safety notice, no unattended automation in MVP |

## 8. What is needed from you

- Capture guide Step 1: about 5 minutes with the heater, an iPhone and a BLE
  scanner app. This is the current blocker.
- The full capture (Step 2) with the vendor app, about 30 minutes
- A decision on scheduled start (section 6, item 5) once the capture shows what
  the heater's own timer supports
- For remote monitoring: somewhere to run the relay that both phones can reach
  (see `relay/README.md`), and a data connection for the phone in the van
