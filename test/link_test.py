#!/usr/bin/env python3
"""
GalaxyNet revival - who may link servers.

  * a network admin (oper "admin"), opered on any leaf, can link and unlink
    any leaf, from the leaf side (/CONNECT <hub>) and from the hub side
    (/CONNECT <leaf> 7000 <hub>: the hub dials the leaf)
  * a leaf's own admin (oper "leafadmin", only on that leaf) can link and
    unlink only their own leaf to the hub, and cannot route other servers
  * a leaf admin password does not work on another leaf

Best run with LINK_AUTOCONNECT=no in .env: with autoconnect on, linkd links an
unlinked leaf back by itself, so the hub-side /CONNECT cannot be told apart.

  python3 link_test.py --leaf1 sg1:6697 --leaf2 sg2:6697 \
      --oper-pass OPER_PASSWORD --leaf1-pass LEAF1_ADMIN_PASSWORD
Server names come from the environment (.env), as in the other tests.
"""
import argparse, os, re, socket, ssl, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--leaf1", default="sg1:6697", help="TLS port of leaf 1")
ap.add_argument("--leaf2", default="sg2:6697", help="TLS port of leaf 2")
ap.add_argument("--oper-pass", required=True)
ap.add_argument("--leaf1-pass", required=True)
ap.add_argument("--services-root", default="", help="NICK:PASSWORD of the Services Root nick, for the OS JUPE checks")
args = ap.parse_args()

E = os.environ
DOMAIN = E.get("NETWORK_DOMAIN") or "galaxynet.org"
HUB = E.get("HUB_NAME") or "hub." + DOMAIN
SG1 = E.get("LEAF1_NAME") or "sg1." + DOMAIN
SG2 = E.get("LEAF2_NAME") or "sg2." + DOMAIN
SVC = E.get("SERVICES_NAME") or "services." + DOMAIN
RUN = str(int(time.time()) % 100000)
failures = 0


def check(name, ok, detail=""):
    global failures
    print(("  PASS  " if ok else "  FAIL  ") + name + (f"   -> {detail}" if detail and not ok else ""))
    failures += 0 if ok else 1


class Client:
    def __init__(self, nick, where):
        h, p = where.rsplit(":", 1)
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        self.sock = ctx.wrap_socket(socket.create_connection((h, int(p)), timeout=10))
        self.nick, self.buf = nick, b""
        self.send(f"NICK {nick}")
        self.send(f"USER {nick} 0 * :link test")
        self.lines(10, r" 376 | 422 ")

    def send(self, line):
        self.sock.sendall((line + "\r\n").encode())

    def lines(self, secs, stop=None):
        out, end = [], time.time() + secs
        while time.time() < end:
            self.sock.settimeout(0.3)
            try:
                d = self.sock.recv(65536)
            except (socket.timeout, ssl.SSLWantReadError):
                continue
            if not d:
                break
            self.buf += d
            while b"\r\n" in self.buf:
                l, self.buf = self.buf.split(b"\r\n", 1)
                l = l.decode(errors="replace")
                if l.startswith("PING"):
                    self.send("PONG" + l[4:])
                    continue
                out.append(l)
                if stop and re.search(stop, l):
                    return out
        return out

    def cmd(self, line, secs=3):
        self.send(line)
        return " | ".join(self.lines(secs))

    def links(self):
        self.send("LINKS")
        return {l.split()[3] for l in self.lines(5, r" 365 ") if " 364 " in l}


def wait_links(c, server, present, secs=30):
    end = time.time() + secs
    while time.time() < end:
        if (server in c.links()) == present:
            return True
        time.sleep(2)
    return False


print("== Network admin, opered on leaf 2")
net = Client("netadm" + RUN, args.leaf2)
check("/oper admin", " 381 " in net.cmd(f"OPER admin {args.oper_pass}"))
if HUB not in net.links():
    net.cmd(f"CONNECT {HUB}")
check("leaf 2 is linked to the hub", wait_links(net, HUB, True))

if SG1 in net.links():
    r = net.cmd(f"SQUIT {SG1} :link test")
    check("network admin unlinks leaf 1 from leaf 2 (remote SQUIT)", wait_links(net, SG1, False), r)
r = net.cmd(f"CONNECT {SG1} 7000 {HUB}")
check("network admin links leaf 1 from the hub side (/CONNECT leaf 7000 hub)", wait_links(net, SG1, True), r)

print("== Leaf 1's own admin, opered on leaf 1")
own = Client("leafadm" + RUN, args.leaf1)
check("/oper leafadmin on leaf 1", " 381 " in own.cmd(f"OPER leafadmin {args.leaf1_pass}"))
r = own.cmd(f"CONNECT {SG2} 7000 {HUB}")
check("leaf admin may NOT route another server (remote CONNECT)", re.search(r" 481 |Permission Denied", r, re.I) is not None, r)
r = own.cmd(f"SQUIT {SG2} :nope")
check("leaf admin may NOT unlink another server", re.search(r" 481 |Permission Denied", r, re.I) is not None, r)
check("... and leaf 2 is still linked", SG2 in net.links())
r = own.cmd(f"SQUIT {HUB} :maintenance")
check("leaf admin unlinks their own leaf from the hub", re.search(rf"Forced server disconnect of {re.escape(HUB)}", r) is not None, r)
wait_links(net, SG1, False, 10)
own.cmd(f"CONNECT {HUB}")
check("leaf admin links their own leaf to the hub (/CONNECT hub)", wait_links(net, SG1, True))

print("== Services link")
r = own.cmd(f"SQUIT {SVC} :nope")
check("leaf admin may NOT unlink services", re.search(r" 481 |Permission Denied", r, re.I) is not None, r)
r = net.cmd(f"SQUIT {SVC} :services maintenance")
check("network admin unlinks services", re.search(rf"Forced server disconnect of {re.escape(SVC)}", r) is not None, r)
check("services relink by themselves (SERVICES_RETRYWAIT)", wait_links(net, SVC, True, 90))

if args.services_root:
    print("== Services Root: OS JUPE keeps a leaf out")
    nick, pw = args.services_root.split(":", 1)
    root = Client(nick, args.leaf1)          # on leaf 1: leaf 2 is the one juped
    r = root.cmd(f"PRIVMSG NS@{SVC} :AUTH {nick} {pw}")
    check("accounts survive services being unlinked (saved on shutdown)", re.search(r"accepted|identified", r, re.I) is not None, r)
    check("Services Root opers", " 381 " in root.cmd(f"OPER admin {args.oper_pass}"))
    r = root.cmd(f"PRIVMSG OS :JUPE {SG2} maintenance", 5)
    check("OS JUPE is accepted", re.search(r"juped|jupe", r, re.I) is not None, r)
    time.sleep(20)   # the real leaf 2 keeps trying to relink, and is refused while juped
    root.send("LINKS")
    lk = " | ".join(root.lines(5, r" 365 "))
    check("the juped name is held by services, not the real leaf", re.search(rf"364 \S+ {re.escape(SG2)} {re.escape(SVC)}", lk) is not None, lk)
    r = root.cmd(f"SQUIT {SG2} :jupe lifted")
    end = time.time() + 60
    ok = False
    while time.time() < end and not ok:
        root.send("LINKS")
        lk = " | ".join(root.lines(5, r" 365 "))
        ok = re.search(rf"364 \S+ {re.escape(SG2)} {re.escape(HUB)}", lk) is not None
        time.sleep(2)
    check("after /SQUIT of the jupe, the real leaf 2 links again", ok, lk)

print("== A leaf admin password is only valid on its own leaf")
other = Client("intruder" + RUN, args.leaf2)
r = other.cmd(f"OPER leafadmin {args.leaf1_pass}")
check("leaf 1's admin password is refused on leaf 2", " 381 " not in r, r)

print()
print("ALL PASSED" if failures == 0 else f"{failures} CHECK(S) FAILED")
sys.exit(1 if failures else 0)
