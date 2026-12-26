# Capture guide — confirming the protocol on your heater

Goal: record what the vendor app and the heater say to each other, so the
draft in [protocol.md](protocol.md) can be confirmed. About 30 minutes.

## Step 1 — Quick look (5 minutes, iPhone only)

1. Install a generic BLE scanner app (for example nRF Connect or LightBlue).
2. Power the heater. Close the vendor app so it is not holding the connection.
3. Scan, find the heater, connect.
4. Note down:
   - the advertised device name
   - every service UUID and, under each, every characteristic UUID with its
     properties (read / write / notify)
5. If there is a characteristic ending `FFE1`: enable notifications on it,
   then write the hex bytes `AA550C220100002F` (a status request, assuming
   PIN 1234 — it changes nothing on the heater).
6. Copy the hex bytes that come back.

That reply alone settles the protocol variant.

## Step 2 — Full capture (Mac + iPhone)

1. On the iPhone, install Apple's Bluetooth logging profile from the Apple
   developer site (Profiles and Logs → Bluetooth for iOS), then restart.
2. On the Mac, install "Additional Tools for Xcode" and open PacketLogger.
3. Connect the iPhone by cable; in PacketLogger choose
   File → New iOS Trace.
4. In the vendor app, do each action below, pausing ~10 seconds between
   them and writing down the time of each:
   - connect
   - leave idle for 30 seconds (shows the polling interval)
   - switch to level mode, set level 3, then level 7
   - switch to thermostat mode, set 20 °C, then 25 °C
   - power on; let it reach running; power off; wait for cooldown to finish
   - change °C/°F if the app offers it
   - set and clear a timer if the app offers it
5. Save the trace and your timestamped notes somewhere outside this
   repository. The trace records all Bluetooth traffic on the phone, not just
   the heater's, so only the extracted heater frames get committed (as test
   fixtures).

## Safety

Run the heater only where you normally would: exhaust outside, ventilation,
CO alarm present. Step 1 does not start the heater.
