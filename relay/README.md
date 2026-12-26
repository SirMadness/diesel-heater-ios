# Heater relay

A small server that passes messages between the phone at the heater and a
second phone somewhere else. You run it yourself; nothing here depends on a
third-party service.

- One file, `relay.py`, Python 3.9 or later, no packages to install.
- It holds the latest status and a short queue of commands per channel, in
  memory only. Restarting it loses nothing that matters: the phones resend.
- It cannot read or forge what it carries. The phones encrypt every message
  with a key that is only ever in the sharing link.

## Run it

```
RELAY_TOKEN=choose-a-long-random-string python3 relay.py --port 8787
```

The token keeps strangers from using your relay. You type it into the app once,
on the phone at the heater.

## Make it reachable

The phones need to reach the relay from wherever they are, so it has to run on
something that is always on and has an address both can get to:

- **A small cloud server or a home machine behind a tunnel**, served over
  https. Put a reverse proxy that handles the certificate (for example Caddy)
  or a tunnel service in front of `relay.py`; the relay itself speaks plain
  http. The app refuses plain http for internet addresses.
- **A private network overlay** (a VPN both phones are on). The app accepts
  plain http for IP addresses, `.local` names and names without a dot. This has
  been tested only against `localhost` in the simulator.

The relay holds requests open for up to 30 seconds while waiting for news
(long polling). A proxy in front of it must allow that; many default to 60
seconds, which is fine.

## Use it

1. On the phone at the heater: Settings → Remote monitoring. Enter the relay's
   address and token, then Start sharing.
2. Send the link to the other phone (AirDrop, or copy and paste). Treat the
   link like a key: anyone holding it can watch the heater, stop it and change
   its target.
3. On the other phone: paste the link under "Monitor a heater remotely".

To cut off a phone that has the link, stop sharing and start again: that makes
a new channel and key, and the old link stops working.

## What a remote phone can and cannot do

It can see status, stop the heater, and change the power level or target
temperature. It cannot start the heater: the message format has no start
request, and the phone at the heater acts on nothing else.

## Warnings

If the heater stops answering the phone beside it for a set time, that phone
sends a warning to the other one. Set the time on the phone at the heater,
under Settings → "Warn if heater is silent for". The other phone shows a
banner and posts a notification, but only while its app is running: without a
paid Apple developer membership there are no push notifications to wake it.

## Test

```
python3 -m unittest discover relay
```
