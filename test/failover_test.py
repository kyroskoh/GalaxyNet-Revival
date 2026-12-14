#!/usr/bin/env python3
"""
GalaxyNet revival - services failover (services and services2), one phase at a time.
test/failover_test.sh stops and starts the services containers between phases.

  --phase before     both servers shown, bots on their home servers; registers a nick
  --phase failover   services is down: services2 answers, with the same data
  --phase failback   services is back and runs again
"""
import json, sys
PHASE = sys.argv[sys.argv.index("--phase") + 1]
del sys.argv[sys.argv.index("--phase"):sys.argv.index("--phase") + 2]
from irctest import *  # noqa: E402

STATE = "/out/failover.json"
S1 = SERVICES
S2 = os.environ.get("SERVICES2_NAME") or "services2." + (os.environ.get("NETWORK_DOMAIN") or "galaxynet.org")


def links(c):
    c.send("LINKS")
    out = {}
    for l in c.drain(2):
        m = re.search(r" 364 \S+ (\S+) (\S+) :", l)
        if m:
            out[m.group(1).lower()] = m.group(2).lower()
    return out


def homes(c):
    for bot, home in (("NS", S1), ("Q", S1), ("MS", S2), ("NOVA", S2)):
        c.send(f"WHOIS {bot}")
        line = c.wait(rf" 312 \S+ {bot} ", 5) or ""
        check(f"{bot} sits on {home}", f" {home} " in line + " ", line)


start = time.time()
wait_for_services(120)
print(f"   services answered after {time.time() - start:.0f}s")
# opers see which server a service sits on, and the services servers in LINKS
op = Client("fop" + RUN, args.hub_tls or hp(args.hub)[0] + ":6697", tls=True)
op.send(f"OPER admin {args.oper_pass}")
check("oper: /oper admin", op.wait(r" 381 ", 5) is not None)
op.drain(1)
homes(op)
tree = links(op)
c = Client("fo" + RUN, args.leaf)
running, behind = (S1, S2) if PHASE != "failover" else (S2, S1)
check(f"{running} links to a hub", tree.get(running.lower(), "") not in ("", S1.lower(), S2.lower()), str(tree))
check(f"{behind} is shown behind {running}", tree.get(behind.lower()) == running.lower(), str(tree))

if PHASE == "before":
    nick = "fo" + RUN
    pw = register(c, f"{nick}@singnet.com.sg")
    ask(c, "MS", f"NOTE {nick} kept across failover", r"sent")
    json.dump({"nick": nick, "pw": pw}, open(STATE, "w"))
else:
    st = json.load(open(STATE))
    u = Client(("fa" if PHASE == "failover" else "fb") + RUN, args.leaf)
    auth_nick = st["nick"]
    ask(u, "NS", f"AUTH {auth_nick} {st['pw']}", r"password accepted", target=f"NS@{SERVICES}")
    ask(u, "MS", "LIST", r"\b1\b|kept", target=f"MS@{S2}")
    ask(u, "NS", f"INFO {auth_nick}", r"registered")

finish()
