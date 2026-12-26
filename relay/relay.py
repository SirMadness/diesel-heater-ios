#!/usr/bin/env python3
"""Store-and-forward relay between the phone at the heater and a remote phone.

The relay never sees heater data in the clear: the phones encrypt everything
with a key the relay does not have. It only holds, per channel, the latest
status blob and a short queue of command blobs, and hands them over.

Python 3.9+, standard library only.

    RELAY_TOKEN=<secret> python3 relay.py --port 8787

Put it behind HTTPS (a reverse proxy or a tunnel) for anything beyond your own
network. See relay/README.md.
"""

import argparse
import hmac
import json
import os
import re
import secrets
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

MAX_BLOB_BYTES = 8192
MAX_CHANNELS = 32
MAX_QUEUED_COMMANDS = 16
COMMAND_TTL_SECONDS = 120
MAX_WAIT_SECONDS = 30

CHANNEL_PATTERN = re.compile(r"^/v1/([0-9a-f]{32})/(status|commands)$")


class Channel:
    def __init__(self):
        self.changed = threading.Condition()
        self.status = None  # (version, blob)
        self.commands = []  # [(id, received_at, blob)]
        self.last_id = 0

    def next_id(self):
        """Millisecond timestamps, forced to increase, so ids stay ordered
        across a relay restart."""
        self.last_id = max(self.last_id + 1, time.time_ns() // 1_000_000)
        return self.last_id

    def drop_expired_commands(self):
        cutoff = time.time() - COMMAND_TTL_SECONDS
        self.commands = [c for c in self.commands if c[1] >= cutoff]


class Relay:
    def __init__(self, token):
        self.token = token
        self.channels = {}
        self.lock = threading.Lock()

    def channel(self, name):
        with self.lock:
            if name not in self.channels:
                if len(self.channels) >= MAX_CHANNELS:
                    return None
                self.channels[name] = Channel()
            return self.channels[name]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    relay = None  # set in main()

    def log_message(self, format, *args):
        pass  # keep quiet; nothing here is worth logging per request

    # -- helpers ----------------------------------------------------------

    def reply(self, code, body=None):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        if data:
            self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(data)

    def authorised(self):
        given = self.headers.get("Authorization", "")
        return hmac.compare_digest(given, "Bearer " + self.relay.token)

    def route(self):
        """Returns (channel, resource, query) or None after replying."""
        if not self.authorised():
            self.reply(401, {"error": "bad token"})
            return None
        url = urlparse(self.path)
        match = CHANNEL_PATTERN.match(url.path)
        if not match:
            self.reply(404, {"error": "not found"})
            return None
        channel = self.relay.channel(match.group(1))
        if channel is None:
            self.reply(507, {"error": "too many channels"})
            return None
        return channel, match.group(2), parse_qs(url.query)

    def read_blob(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length <= 0 or length > MAX_BLOB_BYTES:
            self.reply(413 if length > MAX_BLOB_BYTES else 400, {"error": "bad body size"})
            return None
        try:
            return self.rfile.read(length).decode("ascii")
        except UnicodeDecodeError:
            self.reply(400, {"error": "body must be ASCII"})
            return None

    @staticmethod
    def number(query, name, default, upper=None):
        try:
            value = int(query.get(name, [default])[0])
        except ValueError:
            value = default
        value = max(0, value)
        return min(value, upper) if upper is not None else value

    # -- routes -----------------------------------------------------------

    def do_PUT(self):
        routed = self.route()
        if routed is None:
            return
        channel, resource, _ = routed
        if resource != "status":
            self.reply(405, {"error": "use POST"})
            return
        blob = self.read_blob()
        if blob is None:
            return
        with channel.changed:
            version = channel.next_id()
            channel.status = (version, blob)
            channel.changed.notify_all()
        self.reply(200, {"version": version})

    def do_POST(self):
        routed = self.route()
        if routed is None:
            return
        channel, resource, _ = routed
        if resource != "commands":
            self.reply(405, {"error": "use PUT"})
            return
        blob = self.read_blob()
        if blob is None:
            return
        with channel.changed:
            channel.drop_expired_commands()
            if len(channel.commands) >= MAX_QUEUED_COMMANDS:
                self.reply(429, {"error": "command queue full"})
                return
            command_id = channel.next_id()
            channel.commands.append((command_id, time.time(), blob))
            channel.changed.notify_all()
        self.reply(200, {"id": command_id})

    def do_GET(self):
        routed = self.route()
        if routed is None:
            return
        channel, resource, query = routed
        after = self.number(query, "after", 0)
        wait = self.number(query, "wait", 0, upper=MAX_WAIT_SECONDS)

        with channel.changed:
            if resource == "status":
                channel.changed.wait_for(
                    lambda: channel.status is not None and channel.status[0] > after, timeout=wait)
                status = channel.status
                if status is None or status[0] <= after:
                    self.reply(204)
                else:
                    self.reply(200, {"version": status[0], "blob": status[1]})
            else:
                def waiting():
                    channel.drop_expired_commands()
                    return [c for c in channel.commands if c[0] > after]

                channel.changed.wait_for(lambda: bool(waiting()), timeout=wait)
                found = waiting()
                if not found:
                    self.reply(204)
                else:
                    self.reply(200, {"commands": [{"id": c[0], "blob": c[2]} for c in found]})


def main():
    parser = argparse.ArgumentParser(description="Diesel heater relay")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--token", default=os.environ.get("RELAY_TOKEN"),
                        help="shared secret the phones must present (or set RELAY_TOKEN)")
    args = parser.parse_args()

    token = args.token
    if not token:
        token = secrets.token_urlsafe(24)
        print("No token given. Using this one for this run only:")
        print("  " + token)
        print("Pass it with RELAY_TOKEN next time so the phones keep working.")

    Handler.relay = Relay(token)
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    server.daemon_threads = True
    print(f"Relay listening on {args.host}:{args.port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
