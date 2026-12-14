#!/usr/bin/env python3
"""
policy_test.py - OS SERVER (server allow/deny policy). Run by policy_test.sh,
which sets short timers for the test network.

  python3 policy_test.py main|persist --oper-pass PW --root NICK [--root-pass PW]
"""
import argparse, os, re, socket, ssl, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("phase", choices=["main", "persist"])
ap.add_argument("--oper-pass", required=True)
ap.add_argument("--root", required=True)
ap.add_argument("--sg2-pass", default="")
ap.add_argument("--cache", default="/state/root-pass")
args = ap.parse_args()

E = os.environ
D = E.get("NETWORK_DOMAIN") or "galaxynet.org"
HUB, SG1, SG2 = f"hub.{D}", f"sg1.{D}", f"sg2.{D}"
SVC = E.get("SERVICES_NAME") or f"services.{D}"
RUN = str(int(time.time()) % 100000)
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  PASS  " if ok else "  FAIL  ") + name + (f"   -> {detail[-400:]}" if detail and not ok else ""), flush=True)
    fails += 0 if ok else 1


class C:
    def __init__(self, nick, where):
        h, p = where.rsplit(":", 1)
        ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
        for i in range(20):
            try:
                self.s = ctx.wrap_socket(socket.create_connection((h, int(p)), timeout=10)); break
            except OSError:
                if i == 19: raise
                time.sleep(2)
        self.nick, self.b = nick, b""
        self.send(f"NICK {nick}"); self.send(f"USER {nick[:9]} 0 * :policy test")
        self.read(15, r" 376 | 422 ")

    def send(self, l):
        self.s.sendall((l + "\r\n").encode())

    def read(self, secs, stop=None):
        out, end = [], time.time() + secs
        while time.time() < end:
            self.s.settimeout(0.3)
            try:
                d = self.s.recv(65536)
            except (socket.timeout, ssl.SSLWantReadError):
                continue
            if not d:
                break
            self.b += d
            while b"\r\n" in self.b:
                l, self.b = self.b.split(b"\r\n", 1)
                l = l.decode(errors="replace")
                if l.startswith("PING"):
                    self.send("PONG" + l[4:]); continue
                out.append(l)
                if stop and re.search(stop, l):
                    return out
        return out

    def cmd(self, line, secs=3, stop=None):
        self.send(line)
        return " | ".join(self.read(secs, stop))

    def os(self, line, secs=3):
        return self.cmd(f"PRIVMSG OS@{SVC} :{line}", secs)

    def links(self):
        self.send("LINKS")
        m = {}
        for l in self.read(5, r" 365 "):
            p = l.split()
            if len(p) > 4 and p[1] == "364":
                m[p[3].lower()] = p[4].lower()
        return m


def edge(m, a, b):
    return m.get(a) == b or m.get(b) == a


def wait(c, pred, secs):
    end = time.time() + secs
    m = {}
    while time.time() < end:
        m = c.links()
        if pred(m):
            return True, m
        time.sleep(3)
    return False, m


def root_client(where):
    root = C(args.root, where)
    pw = ""
    try:
        pw = open(args.cache).read().strip()
    except OSError:
        pass
    if not pw:
        r = root.cmd(f"PRIVMSG NS@{SVC} :REGISTER {args.root}.{RUN}@{D}", 5, r"password is")
        m = re.search(r"password is:?\s*\x02?(\S+?)\x02?(\s|$|\|)", r)
        pw = m.group(1) if m else ""
        open(args.cache, "w").write(pw)
    r = root.cmd(f"PRIVMSG NS@{SVC} :AUTH {args.root} {pw}", 4)
    check(f"{args.root} logs in", re.search(r"accepted|identified|recogni", r, re.I) is not None, r)
    check(f"{args.root} opers", " 381 " in root.cmd(f"OPER admin {args.oper_pass}"))
    return root


held = lambda name: (lambda m: m.get(name) == SVC.lower())
on_hub = lambda name: (lambda m: edge(m, name, HUB))

if args.phase == "persist":
    print("== after a services restart")
    root = root_client(f"sg1:6697")
    r = root.os("SERVER LIST")
    check("the lists survive a services restart", "persist.example.net" in r and "mode: \x02OPEN" in r, r)
    ok, m = wait(root, held("persist.example.net"), 30)
    check("denied names are held again after the restart", ok, str(m))
    root.os("SERVER DEL persist.example.net")
    ok, m = wait(root, lambda m: "persist.example.net" not in m, 30)
    check("DEL releases it", ok, str(m))
    print("\nALL PASSED" if not fails else f"\n{fails} CHECK(S) FAILED")
    sys.exit(1 if fails else 0)

print("== who may use it")
plain = C("plain" + RUN, "sg1:6697")
r = plain.cmd(f"PRIVMSG OS@{SVC} :SERVER LIST", 3)
check("a normal user may NOT use OS SERVER", "End of server policy" not in r, r)
root = root_client("sg1:6697")
ok, m = wait(root, lambda m: on_hub(SG1)(m) and on_hub(SG2)(m), 120)
check("network is whole at the start", ok, str(m))
r = root.os("SERVER LIST")
check("SERVER LIST shows mode OPEN", "OPEN" in r and "End of server policy" in r, r)

print("== deny list")
r = root.os(f"SERVER DENY {HUB} malicious")
check("services' uplink hub cannot be denied", "cannot be denied" in r, r)
r = root.os("SERVER DENY * malicious")
check("denying everything is refused", "whole network" in r, r)
r = root.os(f"SERVER DENY {SG2} badcategory")
check("an unknown category is refused", "Unknown category" in r, r)
r = root.os(f"SERVER DENY {SG2} lowsec outdated TLS")
check("DENY sg2 lowsec is accepted", "deny list" in r, r)
ok, m = wait(root, held(SG2), 30)
check("sg2 is split off and its name held by services", ok, str(m))
r = root.os(f"SERVER CHECK {SG2}")
check("CHECK explains why", "may NOT link" in r and "low security" in r, r)
time.sleep(25)
check("the real sg2 cannot come back while denied", held(SG2)(root.links()))
root.os(f"SERVER DEL {SG2}")
ok, m = wait(root, on_hub(SG2), 150)
check("DEL releases the name and sg2 links again", ok, str(m))

print("== allow list")
r = root.os("SERVER ALLOW sg9.example.net")
check("ALLOW in OPEN mode says it only matters in ALLOWLIST mode", "OPEN mode" in r, r)
root.os("SERVER DEL sg9.example.net")
r = root.os("SERVER MODE ALLOWLIST")
check("MODE ALLOWLIST allows the servers linked now", SG1 in r and SG2 in r and "ALLOWLIST" in r, r)
time.sleep(8)
m = root.links()
check("... so nothing splits", on_hub(SG1)(m) and on_hub(SG2)(m), str(m))
root.os(f"SERVER DEL {SG2} ALLOW")
ok, m = wait(root, held(SG2), 30)
check("a server not on the allow list is split off and held", ok, str(m))
r = root.os(f"SERVER CHECK {SG2}")
check("CHECK: not on the allow list", "allow list" in r, r)
root.os(f"SERVER ALLOW {SG2} back again")
ok, m = wait(root, on_hub(SG2), 150)
check("ALLOW lets it link again", ok, str(m))
r = root.os(f"SERVER DENY {SG2} malicious")
check("DENY on an allowed server: accepted", "deny list" in r, r)
ok, m = wait(root, held(SG2), 30)
check("a deny wins over an allow", ok, str(m))
root.os(f"SERVER DEL {SG2} DENY")
ok, m = wait(root, on_hub(SG2), 150)
check("DEL DENY only removes the deny: still allowed, links again", ok, str(m))
r = root.os("SERVER MODE OPEN")
check("MODE OPEN", "now \x02OPEN" in r or "now OPEN" in r, r)

print("== lists, wildcards, expiry")
r = root.os("SERVER DENY +1m evil.example.net,*.botnet.example malicious spam source")
check("several masks at once", r.count("deny list") == 2, r)
ok, m = wait(root, held("evil.example.net"), 20)
check("a denied name without wildcards is held before it ever links", ok, str(m))
r = root.os("SERVER CHECK x.botnet.example")
check("wildcard deny matches", "may NOT link" in r, r)
r = root.os("SERVER LIST DENY")
check("LIST DENY shows both", "evil.example.net" in r and "*.botnet.example" in r, r)
ok, m = wait(root, lambda m: "evil.example.net" not in m, 100)
check("the deny expires and the name is released", ok, str(m))
check("... and is gone from the list", "botnet" not in root.os("SERVER LIST"))

print("== REQUIREOPER: only while one of its own opers is online")
r = root.os(f"SERVER REQUIREOPER {SG2} ON")
check("REQUIREOPER sg2 ON", "opers online" in r, r)
ok, m = wait(root, lambda m: SG2 not in m, 90)
check("sg2 (no oper on it) is split off after the grace time, its name not held", ok, str(m))
if args.sg2_pass:
    adm = C("sg2adm" + RUN, "sg2:6697")
    r = adm.cmd(f"OPER serveradmin {args.sg2_pass}")
    check("sg2's admin opers on sg2", " 381 " in r, r)
    ok, m = wait(root, on_hub(SG2), 150)
    check("with its admin online sg2 links again", ok, str(m))
    time.sleep(45)
    check("... and stays linked past the grace time", on_hub(SG2)(root.links()))
root.os(f"SERVER REQUIREOPER {SG2} OFF")
if args.sg2_pass:
    adm.cmd("QUIT :bye", 1)

print("== TRIAL: a new server on trial (in ALLOWLIST mode)")
r = root.os("SERVER TRIAL *.example.net")
check("a trial is for one server, no wildcards", "not a server name" in r, r)
r = root.os(f"SERVER TRIAL {HUB}")
check("services' uplink needs no trial", "needs no trial" in r, r)
r = root.os(f"SERVER TRIAL PASS {SG2}")
check("PASS on a server not on trial is refused", "not on trial" in r, r)
root.os("SERVER MODE ALLOWLIST")
root.os(f"SERVER DEL {SG2} ALLOW")
ok, m = wait(root, held(SG2), 30)
check("sg2, not on the allow list, is split off", ok, str(m))
if args.sg2_pass:
    adm = C("sg2tr" + RUN, "sg2:6697")
    check("sg2's admin opers on sg2", " 381 " in adm.cmd(f"OPER serveradmin {args.sg2_pass}"))
r = root.os(f"SERVER TRIAL +5m {SG2} new school server")
check("TRIAL sg2 for 5 minutes", "on trial until" in r and "TRIAL PASS" in r, r)
ok, m = wait(root, on_hub(SG2), 150)
check("on trial, sg2 links in ALLOWLIST mode", ok, str(m))
r = root.os(f"SERVER CHECK {SG2}")
check("CHECK shows the trial and the oper rule", "on trial until" in r and "new school server" in r and "own opers" in r, r)
r = root.os("SERVER LIST TRIAL")
check("LIST TRIAL", f"TRIAL {SG2}" in r and "ends" in r, r)
if args.sg2_pass:
    adm.cmd("QUIT :bye", 1)
    ok, m = wait(root, lambda m: SG2 not in m, 90)
    check("on trial, sg2 is split off when none of its opers is online", ok, str(m))
    adm = C("sg2tq" + RUN, "sg2:6697")
    adm.cmd(f"OPER serveradmin {args.sg2_pass}")
    ok, m = wait(root, on_hub(SG2), 150)
    check("... and links again when one is", ok, str(m))
r = root.os(f"SERVER TRIAL +15s {SG2}")
check("TRIAL again changes the end", "still on trial" in r, r)
ok, m = wait(root, held(SG2), 60)
check("a trial that ends without a decision: sg2 follows ALLOWLIST and is split off", ok, str(m))
check("... and the trial is gone", f"TRIAL {SG2}" not in root.os("SERVER LIST TRIAL"))
root.os(f"SERVER TRIAL {SG2}")
ok, m = wait(root, on_hub(SG2), 150)
check("on trial again, sg2 links", ok, str(m))
r = root.os(f"SERVER TRIAL PASS {SG2} a good first month")
check("TRIAL PASS puts it on the allow list", "allow list" in r, r)
r = root.os("SERVER LIST")
check("... for good, and no longer on trial", f"ALLOW {SG2} passed its trial: a good first month" in r and f"TRIAL {SG2}" not in r, r)
r = root.os("SERVER TRIAL sg9.example.net")
check("TRIAL a server that never linked", "on trial" in r, r)
r = root.os("SERVER TRIAL FAIL sg9.example.net")
check("FAIL needs a reason", "Give a reason" in r, r)
r = root.os("SERVER TRIAL FAIL sg9.example.net open proxy found")
check("TRIAL FAIL denies it", "deny list" in r, r)
r = root.os("SERVER CHECK sg9.example.net")
check("... with the reason", "failed its trial: open proxy found" in r, r)
root.os("SERVER DEL sg9.example.net")
root.os("SERVER MODE OPEN")
if args.sg2_pass:
    adm.cmd("QUIT :bye", 1)

print("== flood/bot detection (FLOOD_CONNECTS lowered for the test)")
ok, m = wait(root, on_hub(SG2), 150)
bots = []
for i in range(int(E.get("SERVERPOLICY_FLOOD_CONNECTS") or 60) + 3):
    try:     # a burst of plain connections; they register without waiting
        b = socket.create_connection(("sg2", 6667), timeout=5)
        b.sendall(f"NICK bot{RUN}x{i}\r\nUSER bot 0 * :bot\r\n".encode())
        bots.append(b)
    except OSError:
        pass
    time.sleep(0.2)
for b in bots:   # answer the ping cookie so they register
    try:
        b.settimeout(3)
        d = b""
        while b"PING" not in d:
            d += b.recv(4096)
        cookie = d.split(b"PING", 1)[1].split(b"\r\n")[0].strip()
        b.sendall(b"PONG " + cookie + b"\r\n")
    except OSError:
        pass
root.read(1)
ok, m = wait(root, held(SG2), 40)
check("a server sending a burst of clients is denied automatically (flood_action deny)", ok, str(m))
r = root.os(f"SERVER CHECK {SG2}")
check("... category flooding/botting", "flooding/botting" in r, r)
root.os(f"SERVER DEL {SG2}")
ok, m = wait(root, on_hub(SG2), 150)
check("DEL lets it back", ok, str(m))

print("== left for the persistence check")
root.os("SERVER DENY persist.example.net other kept across restarts")
print("\nALL PASSED" if not fails else f"\n{fails} CHECK(S) FAILED")
sys.exit(1 if fails else 0)
