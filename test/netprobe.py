#!/usr/bin/env python3
"""
netprobe.py - small helper for test/multihub_test.sh (runs in the test container)

  netprobe.py uplinks <server:tlsport> <oper> <pass> <want> [timeout]
      waits until /LINKS shows every "server=uplink" link in <want>
      (space separated, ids or names; "server=-" means: not on the network)
  netprobe.py run <server:tlsport> <oper> <pass> <expect regex> <command> [command ...]
      opers up, sends the commands, checks the replies match <expect>
Server ids are turned into names with SERVER_<ID>_NAME / <id>.<NETWORK_DOMAIN>.
Exit code 0 = ok.
"""
import os, re, socket, ssl, sys, time

E = os.environ
DOMAIN = E.get("NETWORK_DOMAIN") or "galaxynet.org"


def name(x):
    if "." in x or x == "-":
        return x
    return E.get(f"SERVER_{x.upper().replace('-', '_').replace('.', '_')}_NAME") or f"{x}.{DOMAIN}"


class C:
    def __init__(self, where, nick):
        h, p = where.rsplit(":", 1)
        ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
        for i in range(30):
            try:
                self.s = ctx.wrap_socket(socket.create_connection((h, int(p)), timeout=10)); break
            except OSError:
                if i == 29: raise
                time.sleep(2)
        self.b = b""
        self.send(f"NICK {nick}"); self.send(f"USER {nick} 0 * :probe")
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


def oper(where, login, pw):
    c = C(where, "probe%d" % (time.time() * 1000 % 100000))
    c.send(f"OPER {login} {pw}")
    r = " | ".join(c.read(5, r" 381 | 491 | 464 "))
    if " 381 " not in r:
        print("OPER failed:", r[-300:]); sys.exit(2)
    return c


def links(c):
    c.send("LINKS")
    m = {}
    for l in c.read(5, r" 365 "):
        p = l.split()
        if len(p) > 4 and p[1] == "364":
            m[p[3].lower()] = p[4].lower()
    return m


cmd = sys.argv[1]
if cmd == "uplinks":
    where, login, pw, want = sys.argv[2:6]
    timeout = float(sys.argv[6]) if len(sys.argv) > 6 else 90
    pairs = [(name(a).lower(), name(b).lower()) for a, b in (w.split("=") for w in want.split())]
    end = time.time() + timeout
    c = oper(where, login, pw)
    while True:
        m = links(c)
        # /LINKS shows the tree from the server we are on, so a link
        # "a=b" is checked in either direction
        edges = {frozenset((a, b)) for a, b in m.items() if a != b}
        bad = [f"{s}={m.get(s, '-')} (want {u})" for s, u in pairs
               if (u == "-" and s in m) or (u != "-" and frozenset((s, u)) not in edges)]
        if not bad:
            print("ok:", " ".join(f"{s.split('.')[0]}={u.split('.')[0]}" for s, u in pairs)); sys.exit(0)
        if time.time() > end:
            print("TIMEOUT:", "; ".join(bad)); print("links:", m); sys.exit(1)
        time.sleep(3)
elif cmd == "run":
    where, login, pw, expect = sys.argv[2:6]
    c = oper(where, login, pw)
    out = []
    for line in sys.argv[6:]:
        c.send(line)
        out += c.read(4)
    joined = " | ".join(out)
    if re.search(expect, joined, re.I):
        print("ok:", expect); sys.exit(0)
    print("FAILED: wanted", expect, "got:", joined[-600:]); sys.exit(1)
