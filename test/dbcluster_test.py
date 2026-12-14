#!/usr/bin/env python3
"""
GalaxyNet revival - services on a database cluster, one step at a time.
test/dbcluster_test.sh kills database nodes and services between the steps.

  --step register NAME   registers nick NAME<run> and sends it a memo (state in /out)
  --step check NAMES     each nick logs in with its password, and has its memo
"""
import json, sys
i = sys.argv.index("--step")
STEP, NAMES = sys.argv[i + 1], sys.argv[i + 2].split(",")
del sys.argv[i:i + 3]
from irctest import *  # noqa: E402

STATE = "/out/dbcluster.json"
try:
    state = json.load(open(STATE))
except OSError:
    state = {}

start = time.time()
wait_for_services(150)
print(f"   services answered after {time.time() - start:.0f}s")
for name in NAMES:
    if STEP == "register":
        nick = name + RUN
        c = Client(nick, args.leaf)
        pw = register(c, f"{nick}@singnet.com.sg")
        ask(c, "MS", f"NOTE {nick} kept by the cluster", r"sent")
        state[name] = {"nick": nick, "pw": pw}
        c.send("QUIT")
    else:
        st = state[name]
        c = Client("ck" + name[:3] + RUN, args.leaf)
        ask(c, "NS", f"AUTH {st['nick']} {st['pw']}", r"password accepted", target=f"NS@{SERVICES}")
        ask(c, "MS", "LIST", r"\b1\b", )
        c.send("QUIT")
json.dump(state, open(STATE, "w"))
finish()
