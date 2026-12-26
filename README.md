# diesel-heater-ios

An iPhone app to monitor and control a Vevor (and compatible) diesel air heater
over Bluetooth Low Energy. Personal, open-source project; not affiliated with
Vevor.

**Status:** Phase 1 (protocol research). No app yet. See [docs/PROJECT_PLAN.md](docs/PROJECT_PLAN.md).

Target hardware: Vevor S5D225A (12 V), the unit that pairs with the AirHeaterBLE app.

## Layout

- `Sources/HeaterProtocol` — pure Swift frame encoding/decoding, no Apple
  frameworks, so it builds and tests on Linux
- `Tests/HeaterProtocolTests` — unit tests
- `docs/` — project plan, draft protocol spec, capture guide, references

The Xcode app project will be added once the protocol is confirmed.

## Build and test

```
swift build
swift test
```

## Safety

A diesel heater is a combustion appliance. Use a CO alarm, ensure ventilation,
and do not rely on this software for safety.
