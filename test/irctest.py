"""
Shared helpers for the GalaxyNet revival tests (smoke_test.py, edge_test.py).

Common options:
  --leaf HOST:PORT  --hub HOST:PORT  [--leaf2 HOST:PORT]  [--hub-tls HOST:PORT]
  --oper-nick NICK  (the nick named in setup.sh)  --oper-pass PASSWORD  [--oper-nick-pass PASSWORD]
"""
import argparse, os, re, socket, ssl, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--leaf", default="127.0.0.1:6668")
ap.add_argument("--hub", default="127.0.0.1:6668", help="a second server for cross-server checks (a leaf: the hub takes no clients)")
ap.add_argument("--leaf2", default="", help="second leaf (optional)")
ap.add_argument("--hub-host", default="", help="the hub's address, to check that it refuses clients (optional)")
ap.add_argument("--hub-tls", default="", help="hub TLS port for /oper, default <hub host>:6697")
ap.add_argument("--oper-nick", default="kyros")
ap.add_argument("--oper-pass", required=True, help="/oper admin password (OPER_PASSWORD in secrets/galaxynet.env)")
ap.add_argument("--oper-nick-pass", default="", help="NS password of --oper-nick if it is already registered")
ap.add_argument("--verbose", "-v", action="store_true")
args = ap.parse_args()

# Services server name, from .env (the test container gets .env as its environment)
SERVICES = os.environ.get("SERVICES_NAME") or "services." + (os.environ.get("NETWORK_DOMAIN") or "galaxynet.org")
failures = 0
RUN = str(int(time.time()) % 100000)


def hp(s):
    h, p = s.rsplit(":", 1)
    return h, int(p)


class Client:
    def __init__(self, nick, where, tls=False):
        self.nick = nick
        self.sock = socket.create_connection(hp(where), timeout=10)
        if tls:  # self-signed server certificates
            ctx = ssl.create_default_context()
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
            self.sock = ctx.wrap_socket(self.sock)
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


def hub_refuses_clients():
    """The hub has no client port, and its server ports must not register a client."""
    if not args.hub_host:
        return
    try:
        socket.create_connection((args.hub_host, 6667), timeout=5).close()
        check("hub has no client port 6667", False, "port 6667 accepted a connection")
    except OSError:
        check("hub has no client port 6667", True)
    for port, tls in ((7000, True), (7001, True)):
        welcomed = False
        try:
            s = socket.create_connection((args.hub_host, port), timeout=5)
            if tls:
                ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
                s = ctx.wrap_socket(s)
            s.sendall(b"NICK sneaky\r\nUSER sneaky 0 * :x\r\n")
            s.settimeout(5)
            data = b""
            try:
                while True:
                    d = s.recv(4096)
                    if not d:
                        break
                    data += d
            except OSError:
                pass
            welcomed = b" 001 " in data
        except OSError:
            pass
        check(f"hub server port {port} does not register a client", not welcomed)


def wait_for_services(secs=180):
    """waits until NS answers on both test servers (services linked, leaves linked)"""
    end = time.time() + secs
    for where in [args.leaf, args.hub]:
        while True:
            try:
                c = Client("wait" + RUN[-3:] + str(int(time.time()) % 1000), where)
                c.msg("NS", "HELP")
                ok = any(re.match(r":NS!\S+ NOTICE ", l) for l in c.drain(3))
                c.send("QUIT")
                if ok:
                    break
            except OSError:
                pass
            if time.time() > end:
                check(f"services answer on {where}", False)
                return
            time.sleep(3)


def oper_login():
    """Services Root logs in (registering the nick if needed), /opers over TLS,
    and lifts the services session limit for the test's IP. Returns the client."""
    print("== Staff: Services Root logs in, lifts the session limit for the test IP")
    # UnrealIRCd only allows /oper over TLS (except from localhost): use the
    # second server's TLS port
    oper = Client(args.oper_nick, args.hub_tls or hp(args.hub)[0] + ":6697", tls=True)
    # Reuse the password if an earlier test in this container registered the nick
    cache = "/tmp/galaxynet-test-" + args.oper_nick
    pw = args.oper_nick_pass
    if not pw:
        try:
            pw = open(cache).read().strip()
        except OSError:
            pass
    if pw:
        auth(oper, pw)
    else:
        pw = register(oper, f"{args.oper_nick}.{RUN}@galaxynet.org")
        auth(oper, pw)
        try:
            open(cache, "w").write(pw or "")
        except OSError:
            pass
    oper.send(f"OPER admin {args.oper_pass}")
    check("oper: /oper admin", oper.wait(r" 381 ", 5) is not None)
    oper.send(f"USERIP {oper.nick}")
    ip = (oper.wait(r" 340 ", 5) or "").rsplit("@", 1)[-1].strip()
    ask(oper, "OS", f"EXCEPTION ADD +1h {ip} 50 smoke test", r"added|already|set to|updated")
    return oper


def finish():
    print()
    print("ALL PASSED" if failures == 0 else f"{failures} CHECK(S) FAILED")
    sys.exit(1 if failures else 0)
