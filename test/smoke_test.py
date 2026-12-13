#!/usr/bin/env python3
"""
GalaxyNet revival - end-to-end smoke test.

Connects several IRC clients (some on a leaf, some on the hub) and walks
through the classic GalaxyNet commands: NS REGISTER/AUTH, NOVA channel
registration with 6 supporters, Q levels, OPME, AOP, bans, MS memos ...

Usage:
  python3 smoke_test.py --leaf HOST:PORT --hub HOST:PORT --oper-pass PASSWORD [--oper-nick NICK]

  --oper-nick must be the nick named in setup.sh (Services Root).
Exit code 0 = all checks passed.
"""
import argparse, re, socket, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--leaf", default="127.0.0.1:6668")
ap.add_argument("--hub", default="127.0.0.1:6667")
ap.add_argument("--oper-nick", default="kyros")
ap.add_argument("--oper-pass", required=True, help="/oper admin password (OPER_PASSWORD in secrets/galaxynet.env)")
ap.add_argument("--oper-nick-pass", default="", help="NS password of --oper-nick if it is already registered")
ap.add_argument("--verbose", "-v", action="store_true")
args = ap.parse_args()

SERVICES = "services.galaxynet.org"
failures = 0
RUN = str(int(time.time()) % 100000)


def hp(s):
    h, p = s.rsplit(":", 1)
    return h, int(p)


class Client:
    def __init__(self, nick, where):
        self.nick = nick
        self.sock = socket.create_connection(hp(where), timeout=10)
        self.buf = b""
        self.lines = []
        self.send(f"NICK {nick}")
        self.send(f"USER {nick} 0 * :GalaxyNet tester")
        self.wait(r" 001 ", 15)
        self.wait(r" 376 | 422 ", 10)

    def send(self, line):
        self.sock.sendall((line + "\r\n").encode())

    def _read(self, timeout):
        self.sock.settimeout(timeout)
        try:
            data = self.sock.recv(65536)
        except socket.timeout:
            return
        if not data:
            raise ConnectionError(f"{self.nick}: connection closed")
        self.buf += data
        while b"\r\n" in self.buf:
            line, self.buf = self.buf.split(b"\r\n", 1)
            line = line.decode(errors="replace")
            if line.startswith("PING"):
                self.send("PONG" + line[4:])
                continue
            if args.verbose:
                print(f"   [{self.nick}] {line}")
            self.lines.append(line)

    def wait(self, pattern, timeout=6):
        rx = re.compile(pattern, re.I)
        end = time.time() + timeout
        while True:
            for i, l in enumerate(self.lines):
                if rx.search(l):
                    del self.lines[: i + 1]
                    return l
            if time.time() > end:
                return None
            self._read(0.3)

    def drain(self, secs=1.0):
        end = time.time() + secs
        while time.time() < end:
            self._read(0.2)
        out, self.lines = self.lines, []
        return out

    def msg(self, target, text):
        self.send(f"PRIVMSG {target} :{text}")

    def notices_from(self, svc, secs=1.5):
        return [l.split(" :", 1)[1] for l in self.drain(secs)
                if re.match(rf":{svc}!\S+ NOTICE {self.nick} :", l, re.I)]


def check(name, ok, detail=""):
    global failures
    print(("  PASS  " if ok else "  FAIL  ") + name + (f"   -> {detail}" if detail and not ok else ""))
    if not ok:
        failures += 1


def ask(c, svc, text, expect, secs=1.5, target=None):
    """Send to a service; expect is matched against everything received after."""
    c.msg(target or svc, text)
    raw = c.drain(secs)
    replies = [l.split(" :", 1)[1] for l in raw
               if re.match(rf":{svc}!\S+ NOTICE {c.nick} :", l, re.I)]
    others = [l for l in raw if not re.match(rf":{svc}!\S+ NOTICE ", l, re.I)]
    joined = " | ".join(replies + others)
    ok = re.search(expect, joined, re.I) is not None
    check(f"{c.nick}: /msg {target or svc} {text}", ok, joined[:300])
    return joined


def register(c, email):
    r = ask(c, "NS", f"REGISTER {email}", r"password is")
    m = re.search(r"password is \x02?(\S+?)\x02? ", r)
    return m.group(1) if m else None


def auth(c, pw):
    ask(c, "NS", f"AUTH {c.nick} {pw}", r"password accepted|now identified|identified", target=f"NS@{SERVICES}")


print("== Staff: Services Root logs in, lifts the session limit for the test IP")
oper = Client(args.oper_nick, args.hub)
oper.msg("NS", f"AUTH {args.oper_nick} {args.oper_nick_pass}") if args.oper_nick_pass else None
if args.oper_nick_pass:
    check("oper nick AUTH", oper.wait(r"accepted|identified", 5) is not None)
else:
    opw = register(oper, f"{args.oper_nick}.{RUN}@galaxynet.org")
    auth(oper, opw)
oper.send(f"OPER admin {args.oper_pass}")
check("oper: /oper admin", oper.wait(r" 381 ", 5) is not None)
oper.send(f"USERIP {oper.nick}")
ip = (oper.wait(r" 340 ", 5) or "").rsplit("@", 1)[-1].strip()
ask(oper, "OS", f"EXCEPTION ADD +1h {ip} 50 smoke test", r"added|already|set to")

print("== NS: nickname registration (GalaxyNet style, generated password)")
alice = Client("alice" + RUN, args.leaf)
ask(alice, "NS", "VERSION", r"Pulsar")
ask(alice, "NS", "REGISTER alice@gmail.com", r"free e-mail provider")
apw = register(alice, f"alice{RUN}@singnet.com.sg")
auth(alice, apw)
ask(alice, "NS", "WHOAMI", r"alice" + RUN)
ask(alice, "NS", f"WHOIS alice{RUN}", r"registered")

print("== NS on the hub (cross-server)")
sups, suppw = [], {}
for i in range(1, 7):
    s = Client(f"sup{i}x{RUN}", args.hub)
    suppw[s.nick] = register(s, f"sup{i}.{RUN}@nus.edu.sg")
    sups.append(s)
bob = Client("bob" + RUN, args.hub)
bpw = register(bob, f"bob{RUN}@starhub.net.sg")
auth(bob, bpw)

print("== NOVA: channel application with 6 supporters")
chan = "#galaxy" + RUN
alice.send(f"JOIN {chan}")
alice.wait(r" 366 ")
ask(alice, "NOVA", f"REGISTER {chan} {sups[0].nick} {sups[1].nick}", r"MUST include 6")
ask(alice, "NOVA", f"REGISTER {chan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(alice, "NOVA", "STATUS", r"pending review")

print("== Staff approves (Services Root, opered)")
ask(oper, "NOVA", "LIST", re.escape(chan))
ask(oper, "NOVA", f"APPROVE {chan}", r"registered to")
got = alice.wait(rf":NOVA!\S+ (NOTICE|PRIVMSG) {alice.nick} :.*Congratulations", 5)
check("alice told her channel is registered", got is not None)
alice.send(f"NAMES {chan}")
names = alice.wait(r" 353 ", 5) or ""
check("Q sits in the channel (bs_autoassign)", re.search(r"[@ :~&]Q\b", names) is not None, names)

print("== Q: access levels 0-500")
ask(alice, "Q", f"ACCESS {chan}", r"\b500\b")
ask(alice, "Q", f"ADD {chan} {bob.nick} 150", r"added|level 150")
ask(alice, "Q", f"CHLV {chan} {bob.nick} 100", r"modified|level")
ask(alice, "Q", f"CHECK {chan} {bob.nick}", r"\b100\b")
ask(alice, "Q", f"LIST {chan}", bob.nick)

print("== Q: OPME / OP / DEOPME with bob (level 100, on the hub)")
bob.send(f"JOIN {chan}")
bob.wait(r" 366 ")
bob.drain(1)
ask(bob, "Q", "OPME", r"Opped you on 1 channel")
ask(bob, "Q", f"OP {chan} {alice.nick}", r"Access denied")
carol = Client("carol" + RUN, args.leaf)
carol.send(f"JOIN {chan}")
carol.wait(r" 366 ")
ask(alice, "Q", f"CHLV {chan} {bob.nick} 150", r"modified|level")
ask(bob, "Q", f"OP {chan} {carol.nick}", rf"MODE {chan} \+o {carol.nick}")
ask(bob, "Q", f"DEOP {chan} {alice.nick}", r"Access denied")   # can't touch a higher level
ask(alice, "Q", f"CHLV {chan} {bob.nick} 100", r"modified|level")
ask(bob, "Q", f"OPME {chan}", rf"MODE {chan} \+o {bob.nick}")
ask(bob, "Q", "GACCESS", chan)
ask(bob, "Q", f"DEOPME {chan}", rf"MODE {chan} -o {bob.nick}")
ask(bob, "Q", f"VOICEME {chan}", rf"MODE {chan} \+v {bob.nick}")

print("== Q: AOP (per-user auto-op, level 400)")
ask(bob, "Q", f"AOP {chan} {bob.nick} ON", r"Access denied")
ask(alice, "Q", f"AOP {chan} {bob.nick} ON", r"Auto-op .* is now .*ON")
bob.send(f"PART {chan}")
bob.drain(1)
bob.send(f"JOIN {chan}")
check("bob auto-opped on rejoin", bob.wait(rf"MODE {chan} \+o {bob.nick}", 5) is not None)

print("== Q: topic, settings, bans")
ask(alice, "Q", f"CHTOPIC {chan} Welcome to GalaxyNet Singapore!", r"TOPIC .*Welcome to GalaxyNet")
ask(alice, "Q", f"SET {chan} INFO Singapore chat since 1997", r"description")
ask(alice, "Q", f"CHANINFO {chan}", r"Singapore chat since 1997")
ask(alice, "Q", f"BAN {chan} *!*@evil.example.com flooding", r"\+b \*!\*@evil")
ask(alice, "Q", f"BANS {chan}", r"evil\.example\.com")
ask(alice, "Q", f"PBAN {chan} *!*@spam.example.com spammer", r"added to .*(autokick|AKICK)")
ask(alice, "Q", f"PBANS {chan}", r"spam\.example\.com")
ask(alice, "Q", f"UNPBAN {chan} *!*@spam.example.com", r"deleted")
ask(alice, "Q", f"CLEARBANS {chan}", r"-b \*!\*@evil")
ask(alice, "Q", f"BANS {chan}", r"0 ban")
ask(alice, "Q", f"CYCLE {chan}", r"Cycled")
ask(alice, "Q", f"STATUS {chan}", r"Founder")

print("== MS: memos across servers")
ask(alice, "MS", f"NOTE {bob.nick} Jom makan tonight?", r"sent")
bob.drain(1)
ask(bob, "MS", "LIST", r"alice" + RUN)
ask(bob, "MS", "READ 1", r"Jom makan")
ask(bob, "MS", "ERASE 1", r"deleted")

print("== NS REMOVE: kick an impostor off your nick")
victim = sups[0]
vnick, vpw = victim.nick, suppw[victim.nick]
victim.send("QUIT :bye")
time.sleep(1)
imp = Client(vnick, args.leaf)                 # impostor takes the nick on the leaf
owner = Client("own" + RUN, args.hub)
ask(owner, "NS", f"REMOVE {vnick} {vpw}", r"regained control")
check("impostor lost the nick", imp.wait(rf"NICK :?Guest|KILL {vnick}|Closing Link", 5) is not None)

print("== Q REMOVEME / FORGET")
ask(bob, "Q", f"REMOVEME {chan}", r"removed")
ask(alice, "Q", f"FORGET {chan}", r"dropped")

print()
print("ALL PASSED" if failures == 0 else f"{failures} CHECK(S) FAILED")
sys.exit(1 if failures else 0)
