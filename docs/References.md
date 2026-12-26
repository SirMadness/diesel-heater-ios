# References

Sources that informed decisions in this project. Protocol facts were taken
from these; no code was copied.

- [diesel-heater-ble](https://pypi.org/project/diesel-heater-ble/) (v0.3.16, MIT)
  — Python protocol library for Vevor, Hcalory, Sunster and other BLE heaters.
  - Why: main source for the four AA55/AA66 status layouts, XOR key, command
    frame and its test vectors.
- [bderleta/vevor-ble-bridge](https://github.com/bderleta/vevor-ble-bridge) (GPLv3)
  — MQTT bridge built on the AirHeaterBLE protocol.
  - Why: source for the FFE0/FFE1 UUIDs and an independent check of the plain
    frame layouts. GPL: read for facts only, do not copy code into this
    MIT project.
- [vevor-heater-ble](https://pypi.org/project/vevor-heater-ble/) (v0.1.3, MIT)
  — small Python API for BLE Vevor heaters.
  - Why: third independent check of the command frame and plain AA55 layout;
    source for the command-echo byte and status checksum.
- [Home Assistant forum: Vevor diesel heater control](https://community.home-assistant.io/t/vevor-diesel-heater-control-development-in-progress/832159)
  - Why: community context on controller variants; not yet read in detail.
- [spin877/Bruciatore_BLE](https://github.com/spin877/Bruciatore_BLE)
  - Why: original sniffing work credited by the bridge project; not yet read.
