# diesel-heater-ios

An iPhone app to monitor and control a Vevor (and compatible) diesel air heater
over Bluetooth Low Energy. Personal, open-source project; not affiliated with
Vevor.

**Status:** the app runs against a built-in simulated heater. It has not yet
talked to a real heater: the Bluetooth protocol is a draft awaiting captures
from the target unit. See [docs/PROJECT_PLAN.md](docs/PROJECT_PLAN.md).

Target hardware: Vevor S5D225A (12 V), the unit that pairs with the AirHeaterBLE app.

## Layout

- `Sources/HeaterProtocol` — pure Swift: command frames, XOR step,
  notification reassembly, status model and a status decoder for the heater's layout
- `Sources/HeaterKit` — transport interface, simulated heater, and
  `HeaterStore` (connection, polling, commands, safety rules)
- `Sources/HeaterBLE` — CoreBluetooth transport and device scanner
- `Sources/HeaterRelay` — remote monitoring: encryption, relay client, the
  bridge on the phone at the heater, and the remote phone's model
- `Sources/HeaterUI` — SwiftUI screens
- `App/` — the Xcode project; a thin shell that shows `HeaterUI`
- `relay/` — the relay server (Python, standard library only) and its tests
- `Tests/` — unit tests; those for `HeaterProtocol` and `HeaterKit` also run
  on Linux CI
- `docs/` — project plan, draft protocol spec, capture guide, references

## Build and test

```
swift build
swift test
```

## Run the app

Open `App/DieselHeater.xcodeproj` in Xcode.

- **Simulator:** pick an iPhone simulator and run. The simulator has no
  Bluetooth, so choose "Try the demo heater". Settings has demo controls for
  causing a fault and dropping the connection.
- **Your iPhone:** in the target's Signing & Capabilities tab, choose your
  team (a free Apple ID works) and change the bundle identifier to one of your
  own. With a free Apple ID the app stops opening after 7 days; run it from
  Xcode again to renew it.

## Remote monitoring

A second iPhone can watch the heater from anywhere through a relay you run
yourself. The phone at the heater stays connected over Bluetooth, plugged in,
with the app open, and shares status through the relay. The second phone can
stop the heater and change its target but cannot start it. Messages are
encrypted between the two phones; the relay cannot read them. See
[relay/README.md](relay/README.md).

## Safety

A diesel heater is a combustion appliance. Use a CO alarm, ensure ventilation,
and do not rely on this software for safety.
