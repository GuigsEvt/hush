"""Stands in for the Hush backend in Swift tests. Behaviour is chosen by FAKE_MODE:
   normal  answers requests; "crash" exits with code 3
   crash   exits immediately with code 2 (after printing to stderr)"""
import json, os, sys

if os.environ.get("FAKE_MODE") == "crash":
    sys.stderr.write("boom\n")
    sys.exit(2)

def out(msg):
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()

out({"event": "ready", "data": {"version": "9.9"}})
for line in sys.stdin:
    msg = json.loads(line)
    cmd, args, i = msg["cmd"], msg.get("args") or {}, msg["id"]
    if cmd == "echo":
        out({"event": "level", "data": {"value": 0.5}})
        out({"id": i, "ok": True, "result": args})
    elif cmd == "fail":
        out({"id": i, "ok": False, "error": "nope"})
    elif cmd == "crash":
        sys.exit(3)
    elif cmd == "pid":
        out({"id": i, "ok": True, "result": os.getpid()})
