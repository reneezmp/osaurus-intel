#!/usr/bin/env python3
"""Local fake OpenAI-compatible provider for testing the Intel dev build.
Listens on 127.0.0.1 only. The reply depends on a keyword in the latest user
message. Keywords: BIG REPLY (speed test), WRITE TWO, CONFIG PLAN, ANNOUNCE, SLOW, FAIL NOW (HTTP 400), MIDERROR, TRUNCATE,
ASK COLOUR (clarify), ASK MANY (several answers), ASK LONG (a tall card), MAC EDIT / MAC CLOSE (Mac Automation on an open TextEdit
document named $MOCK_DOC, default qa.txt; it never names another document).
Every request body is appended to $MOCK_LOG (default
/tmp/osaurus-gate/mock-requests.jsonl); headers are never logged.
Run: /usr/bin/python3 -I scripts/test/mock_provider.py, then add a custom
provider HTTP 127.0.0.1:8765 /v1, no auth, in the dev app."""
import json, os, sys, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG = os.environ.get("MOCK_LOG", "/tmp/osaurus-gate/mock-requests.jsonl")
os.makedirs(os.path.dirname(LOG), exist_ok=True)
MODEL = "mock-model"
DOC = os.environ.get("MOCK_DOC", "qa.txt")
MAC = {
    "MAC EDIT": ("Replace the text of the TextEdit document %s with QA two" % DOC,
                 'tell application "TextEdit" to set text of document "%s" to "QA two"' % DOC),
    "MAC CLOSE": ("Close the TextEdit document %s without saving" % DOC,
                  'tell application "TextEdit" to close document "%s" saving no' % DOC),
}


def last_user(msgs):
    for m in reversed(msgs):
        if m.get("role") == "user":
            c = m.get("content")
            if isinstance(c, list):
                return " ".join(p.get("text", "") for p in c if isinstance(p, dict))
            return c or ""
    return ""


def chunk(delta, finish=None, usage=None):
    d = {"id": "chatcmpl-mock", "object": "chat.completion.chunk", "created": int(time.time()),
         "model": MODEL, "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
    if usage:
        d["usage"] = usage
    return d


def tool_call(idx, name, args):
    return {"index": idx, "id": "call_%s" % uuid.uuid4().hex[:12], "type": "function",
            "function": {"name": name, "arguments": json.dumps(args)}}


class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *a):
        sys.stderr.write("mock: " + (fmt % a) + "\n")

    def _json(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        if self.path.rstrip("/").endswith("models"):
            return self._json(200, {"object": "list", "data": [{"id": MODEL, "object": "model", "owned_by": "mock"}]})
        self._json(404, {"error": {"message": "not found"}})

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(n) or b"{}")
        with open(LOG, "a") as f:
            f.write(json.dumps({"path": self.path, "body": body}) + "\n")
        if not self.path.rstrip("/").endswith("chat/completions"):
            return self._json(404, {"error": {"message": "not found"}})
        msgs = body.get("messages", [])
        text = last_user(msgs)
        tools = [t.get("function", {}).get("name") for t in body.get("tools", []) or []]
        tool_results = [m for m in msgs if m.get("role") == "tool"]
        stream = body.get("stream", False)
        usage = {"prompt_tokens": 11, "completion_tokens": 7, "total_tokens": 18}

        if "FAIL NOW" in text.upper():
            return self._json(400, {"error": {"message": "Mock failure on purpose"}})

        if not stream:
            return self._json(200, {"id": "x", "object": "chat.completion", "model": MODEL,
                "choices": [{"index": 0, "finish_reason": "stop",
                             "message": {"role": "assistant", "content": "Mock title"}}], "usage": usage})

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

        def send(d):
            self.wfile.write(b"data: " + json.dumps(d).encode() + b"\n\n")
            self.wfile.flush()

        def say(s, delay=0.02):
            for w in s.split(" "):
                send(chunk({"content": w + " "}))
                time.sleep(delay)

        def done(finish="stop"):
            send(chunk({}, finish, usage))
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()

        try:
            key = text.upper()
            asked_now = (msgs or [{}])[-1].get("role") == "user"
            if "run_applescript" in tools:  # the Mac Automation subagent
                if not tool_results:
                    script = next((c for t, c in MAC.values() if t in json.dumps(msgs)), None)
                    if script:
                        send(chunk({"role": "assistant", "tool_calls": [
                            tool_call(0, "run_applescript", {"script": script})]}))
                        return done("tool_calls")
                say("The script step is over.")
                return done()
            if "ASK COLOUR" in key and asked_now:
                send(chunk({"role": "assistant", "tool_calls": [tool_call(0, "clarify", {
                    "question": "Which colour do you prefer?", "options": ["Red", "Blue"]})]}))
                return done("tool_calls")
            if ("ASK MANY" in key or "ASK LONG" in key) and asked_now:
                long = "ASK LONG" in key
                parts = "\n".join("%d. Part number %d of the question?" % (i, i) for i in range(1, 19 if long else 3))
                options = ["Answer %d, close to the 80-character limit so it wraps in a small window" % i
                           for i in range(1, 7 if long else 4)]
                send(chunk({"role": "assistant", "tool_calls": [tool_call(0, "clarify", {
                    "question": "A few things first:\n" + parts, "options": options,
                    "allowMultiple": not long})]}))
                return done("tool_calls")
            mac = next((k for k in MAC if k in key), None)
            if mac and (msgs or [{}])[-1].get("role") == "user":
                send(chunk({"role": "assistant", "tool_calls": [
                    tool_call(0, "applescript", {"task": MAC[mac][0]})]}))
                return done("tool_calls")
            if mac and tool_results:
                say("Tool said: " + str(tool_results[-1].get("content")))
                return done()
            if "WRITE TWO" in key and not tool_results:
                send(chunk({"role": "assistant", "tool_calls": [
                    tool_call(0, "file_write", {"path": "mock_a.txt", "content": "A"}),
                    tool_call(1, "file_write", {"path": "mock_b.txt", "content": "B"})]}))
                return done("tool_calls")
            if "CONFIG PLAN" in key and not tool_results:
                send(chunk({"role": "assistant", "tool_calls": [tool_call(0, "osaurus_config", {
                    "action": "apply",
                    "yaml": "version: 1\ndelegation:\n  budget_max_tokens: 2048\n"})]}))
                return done("tool_calls")
            if "ANNOUNCE" in key and len([m for m in msgs if m.get("role") == "assistant"]) == 0:
                say("Let me write the file:")
                return done("stop")
            if "BIG REPLY" in key:
                # Same text every time, ~20 s: for comparing builds.
                for i in range(60):
                    text = ("## Section %d\n\nSome **bold** text with `code` and a list:\n\n- one\n- two\n- three\n\n"
                            "```swift\nfunc f%d(_ x: Int) -> Int { x * %d }\n```\n\n| a | b |\n|---|---|\n| %d | x |\n\n") % (i, i, i, i)
                    for k in range(0, len(text), 12):
                        send(chunk({"content": text[k:k + 12]}))
                        time.sleep(0.02)
                return done()
            if "SLOW" in key:
                for i in range(200):
                    send(chunk({"content": "word%d " % i}))
                    time.sleep(0.25)
                return done()
            if "MIDERROR" in key:
                say("Partial answer before the provider fails.")
                send({"error": {"message": "mock provider exploded mid-stream", "code": "mock_error"}})
                return
            if "TRUNCATE" in key:
                say("This answer is cut off because")
                return done("length")
            if tool_results:
                say("Done. Tool results received: %d." % len(tool_results))
                return done()
            say("Mock reply. Tools offered: %d. Names: %s" % (len(tools), ", ".join(sorted(tools)[:12])))
            return done()
        except (BrokenPipeError, ConnectionResetError):
            sys.stderr.write("mock: client closed the stream\n")


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
