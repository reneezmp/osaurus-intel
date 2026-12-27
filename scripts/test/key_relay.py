#!/usr/bin/env python3
"""Lets the Intel dev build use a real provider while its Keychain is off
(run_dev_app.sh). Asks for the API key without showing it, keeps it in memory
only, and adds it to requests from this Mac. Never logs keys, headers or text.
The person who owns the key runs this and types it; Ctrl-C ends it.
Run: /usr/bin/python3 -I scripts/test/key_relay.py [https://api.deepseek.com]
Then add a custom provider HTTP 127.0.0.1:8766 /v1, no auth, in the dev app.
While it runs, any app on this Mac can use the key through it, so it stops
after MAX_REQUESTS chat requests."""
import getpass, http.client, os, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

BASE = urlparse(sys.argv[1] if len(sys.argv) > 1 else "https://api.deepseek.com")
MAX_REQUESTS = int(os.environ.get("RELAY_MAX", "150"))
HOSTS = {"127.0.0.1:8766", "localhost:8766"}
lock, used, KEY = threading.Lock(), 0, ""


class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *a):
        pass

    def refuse(self, code):
        self.send_response(code)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def relay(self, method, path, body=None):
        global used
        # Browser pages must not reach the key.
        if self.headers.get("Host") not in HOSTS or self.headers.get("Origin"):
            return self.refuse(403)
        if method == "POST":
            with lock:
                used += 1
                count = used
            if count > MAX_REQUESTS:
                return self.refuse(429)
            print("request %d of %d" % (count, MAX_REQUESTS), flush=True)
        conn = http.client.HTTPSConnection(BASE.hostname, BASE.port or 443, timeout=300)
        try:
            conn.request(method, BASE.path.rstrip("/") + path, body, {
                "Authorization": "Bearer " + KEY, "Content-Type": "application/json"})
            r = conn.getresponse()
            self.send_response(r.status)
            self.send_header("Content-Type", r.getheader("Content-Type", "application/json"))
            self.end_headers()
            while True:
                part = r.read1(65536)
                if not part:
                    break
                self.wfile.write(part)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except (OSError, http.client.HTTPException) as e:
            print("connection problem: " + type(e).__name__, flush=True)
        finally:
            conn.close()

    def do_GET(self):
        if self.path == "/v1/models":
            return self.relay("GET", self.path)
        self.refuse(404)

    def do_POST(self):
        if self.path == "/v1/chat/completions":
            return self.relay("POST", self.path, self.rfile.read(int(self.headers.get("Content-Length", 0))))
        self.refuse(404)


if __name__ == "__main__":
    if BASE.scheme != "https":
        sys.exit("The provider address must start with https://")
    KEY = getpass.getpass("API key for %s (not shown): " % BASE.hostname).strip()
    if not KEY:
        sys.exit("No key typed.")
    print("Relay on 127.0.0.1:8766. Ctrl-C to stop.", flush=True)
    try:
        ThreadingHTTPServer(("127.0.0.1", 8766), H).serve_forever()
    except KeyboardInterrupt:
        print("\nStopped; the key is gone from memory.")
