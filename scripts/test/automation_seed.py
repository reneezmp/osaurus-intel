#!/usr/bin/env python3
"""Setup and local feed for checking Automations in the dev app
(docs/AUTOMATIONS_INTEL.md "Checking in the app").
  automation_seed.py make <folder>   writes a data folder for DEV_SEED: old
      schedules/ and watchers/ to migrate, plus events/ with the other kinds.
  automation_seed.py feed <folder>   serves the feed on 127.0.0.1:8770; each
      line added to <folder>/feed.txt becomes a new item.
Everything answers through mock_provider.py. Run with /usr/bin/python3 -I."""
import datetime, html, json, os, shutil, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
AGENT = "00000000-0000-4000-8000-0000000000A1"
MODEL = "mock/mock-model"


def uid(n):
    return "00000000-0000-4000-8000-%012X" % n


def stamp(minutes=0):
    t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=minutes)
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def make(root):
    if os.path.exists(root) and os.listdir(root):
        sys.exit("refusing: %s is not empty" % root)
    shutil.copytree(os.path.join(HERE, "dev-seed"), root, dirs_exist_ok=True)
    # Next to the folder: run_dev_app.sh copies the folder and removes the copy.
    watched = os.path.abspath(root).rstrip("/") + "-watched"
    os.makedirs(watched, exist_ok=True)
    agent_file = os.path.join(root, "agents", AGENT + ".json")
    agent = json.load(open(agent_file))
    agent["defaultModel"] = MODEL
    json.dump(agent, open(agent_file, "w"), indent=1)

    def put(folder, n, **fields):
        os.makedirs(os.path.join(root, folder), exist_ok=True)
        body = dict(id=uid(n), isEnabled=True, parameters={}, createdAt=stamp(-9000), updatedAt=stamp(-9000), **fields)
        json.dump(body, open(os.path.join(root, folder, uid(n) + ".json"), "w"), indent=1)

    def event(n, name, source, action, **more):
        put("events", n, name=name, source=source, action=action, **more)

    def ask(text):
        return {"kind": "prompt", "prompt": {"instructions": text, "model": MODEL}}

    # The old files, as 1.0.67 wrote them.
    put("schedules", 0xB1, name="Old every 5 minutes", instructions="OLD SCHEDULE", agentId=AGENT,
        frequency={"everyNMinutes": {"minutes": 5}}, lastRunAt=stamp(-1))
    put("schedules", 0xB2, name="Old one-time, done", instructions="MUST NOT RUN", agentId=AGENT,
        frequency={"once": {"date": stamp(-600)}}, lastRunAt=stamp(-600))
    put("schedules", 0xB3, name="Old, agent deleted", instructions="MUST NOT RUN", agentId=uid(0xDEAD),
        frequency={"everyNMinutes": {"minutes": 5}})
    put("watchers", 0xB4, name="Old watcher", instructions="OLD WATCHER", agentId=AGENT, watchPath=watched,
        recursive=False, responsiveness="fast")
    open(os.path.join(root, "schedules", uid(0xBAD) + ".json"), "w").write("{broken")

    event(0xC1, "Feed news", {"kind": "rss", "rss": {"url": "http://127.0.0.1:8770/feed.xml", "pollIntervalSeconds": 60}},
          ask("FEED {{feed.item.title}}"))
    event(0xC2, "Calculator opens", {"kind": "mac_app", "macApp": {
        "bundleID": "com.apple.calculator", "name": "Calculator", "events": ["launched", "quit"]}}, ask("MAC APP"))
    event(0xC3, "Osaurus starts", {"kind": "app", "app": {"reasons": ["app_launched"]}}, ask("APP STARTED"))
    event(0xC4, "Fails on purpose", {"kind": "app", "app": {"reasons": ["app_launched"]}},
          {"kind": "prompt", "prompt": {"instructions": "FAIL NOW", "model": MODEL}})
    event(0xC5, "When one fails", {"kind": "run_failed", "runFailed": {}}, ask("ONE FAILED"))
    # From a newer Osaurus: must be left alone.
    event(0xC6, "Webhook", {"kind": "webhook", "webhook": {"slug": "x"}}, ask("MUST NOT RUN"))
    print(root)


def feed(root):
    path = os.path.join(root, "feed.txt")

    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            lines = open(path).read().splitlines() if os.path.exists(path) else []
            items = "".join("<item><guid>i%d</guid><title>%s</title><description>Body %d</description></item>"
                            % (i, html.escape(t), i) for i, t in enumerate(lines))
            body = ("<?xml version='1.0'?><rss version='2.0'><channel><title>QA</title>%s</channel></rss>" % items).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/rss+xml")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    HTTPServer(("127.0.0.1", 8770), H).serve_forever()


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("make", "feed"):
        sys.exit(__doc__)
    {"make": make, "feed": feed}[sys.argv[1]](sys.argv[2])
