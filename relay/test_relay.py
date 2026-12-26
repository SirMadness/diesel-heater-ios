"""Tests for relay.py. Run with: python3 -m unittest discover relay"""

import json
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import relay

CHANNEL = "0123456789abcdef0123456789abcdef"


class RelayTests(unittest.TestCase):
    def setUp(self):
        relay.Handler.relay = relay.Relay("secret")
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}/v1/{CHANNEL}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def call(self, method, path, body=None, token="secret", base=None):
        request = urllib.request.Request(
            (base or self.base) + path, method=method,
            data=body.encode() if body is not None else None,
            headers={"Authorization": "Bearer " + token})
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                raw = response.read()
                return response.status, json.loads(raw) if raw else None
        except urllib.error.HTTPError as error:
            return error.code, None

    def test_rejects_wrong_token(self):
        self.assertEqual(self.call("GET", "/status", token="nope")[0], 401)

    def test_rejects_malformed_channel(self):
        code, _ = self.call("GET", "/status", base="http://127.0.0.1:%d/v1/short" % self.server.server_address[1])
        self.assertEqual(code, 404)

    def test_status_round_trip(self):
        self.assertEqual(self.call("GET", "/status")[0], 204)
        code, put = self.call("PUT", "/status", "blob-one")
        self.assertEqual(code, 200)
        code, got = self.call("GET", "/status")
        self.assertEqual((code, got["blob"], got["version"]), (200, "blob-one", put["version"]))
        self.assertEqual(self.call("GET", f"/status?after={put['version']}")[0], 204)

    def test_status_long_poll_wakes_on_update(self):
        _, first = self.call("PUT", "/status", "old")
        result = {}

        def poll():
            result["reply"] = self.call("GET", f"/status?after={first['version']}&wait=5")

        thread = threading.Thread(target=poll)
        started = time.time()
        thread.start()
        time.sleep(0.2)
        self.call("PUT", "/status", "new")
        thread.join(timeout=5)
        self.assertEqual(result["reply"][1]["blob"], "new")
        self.assertLess(time.time() - started, 3)

    def test_commands_are_delivered_in_order_after_cursor(self):
        _, a = self.call("POST", "/commands", "a")
        _, b = self.call("POST", "/commands", "b")
        self.assertLess(a["id"], b["id"])
        _, got = self.call("GET", "/commands")
        self.assertEqual([c["blob"] for c in got["commands"]], ["a", "b"])
        _, got = self.call("GET", f"/commands?after={a['id']}")
        self.assertEqual([c["blob"] for c in got["commands"]], ["b"])
        self.assertEqual(self.call("GET", f"/commands?after={b['id']}")[0], 204)

    def test_old_commands_expire(self):
        self.call("POST", "/commands", "a")
        channel = relay.Handler.relay.channels[CHANNEL]
        channel.commands = [(c[0], c[1] - relay.COMMAND_TTL_SECONDS - 1, c[2]) for c in channel.commands]
        self.assertEqual(self.call("GET", "/commands")[0], 204)

    def test_oversized_body_is_refused(self):
        self.assertEqual(self.call("PUT", "/status", "x" * (relay.MAX_BLOB_BYTES + 1))[0], 413)

    def test_command_queue_is_bounded(self):
        for _ in range(relay.MAX_QUEUED_COMMANDS):
            self.assertEqual(self.call("POST", "/commands", "c")[0], 200)
        self.assertEqual(self.call("POST", "/commands", "c")[0], 429)


if __name__ == "__main__":
    unittest.main()
