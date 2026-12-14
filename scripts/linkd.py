#!/usr/bin/env python3
"""
linkd - automatic linking and link optimisation for one GalaxyNet server.

Runs next to UnrealIRCd in every server container and talks to it through
its local JSON-RPC socket (server.list / server.connect / server.disconnect).
The network is always a tree (IRC allows no loops); linkd keeps it in this
shape:

  hubs    the first hub in HUBS that is up is the core. Every other hub
          links to the highest-priority hub that is up, so hubs form a star
          around the core. When a higher-priority hub comes back, the hubs
          move back under it.
  leaves  each leaf links to the best hub: same region first
          (SERVER_<ID>_REGION), then the lowest round-trip time, measured as
          the TCP connect time to the hub's server port. Hubs that measure the
          same are picked at random. When all hubs are down, a network admin
          may link leaves to each other by hand; once a hub is back, the
          leaves move back to it.

Settings (.env):
  LINK_AUTOCONNECT=yes        link when not linked (no = only opers link)
  LINK_OPTIMIZE=yes           move links to a better hub / back under the core
  LINK_REQUIRE_LOCAL_OPER=no  yes = a leaf only links by itself while one of
                              its own opers is online on it
  LINK_CHECK_INTERVAL=20      seconds between checks
  LINK_REHOME_MARGIN_MS=30    a hub must be this much faster to move to it ...
  LINK_REHOME_ROUNDS=3        ... for this many checks in a row
  LINK_MAX_BACKOFF=600        a link that keeps failing or being cut off
                              (e.g. by services' server policy) is retried
                              less and less often, up to this many seconds
  LINKD_FAKE_RTT=             testing only: "hub=5,hub2=80" (ms per hub id)
"""
import json, os, random, socket, statistics, sys, time

SOCK = "/opt/unrealircd/data/rpc.socket"
TOPO = "/opt/unrealircd/data/topology.json"
E = os.environ


def yes(name, default):
    return (E.get(name) or default).strip().lower() in ("yes", "on", "true", "1")


AUTOCONNECT = yes("LINK_AUTOCONNECT", "yes")
OPTIMIZE = yes("LINK_OPTIMIZE", "yes")
REQUIRE_OPER = yes("LINK_REQUIRE_LOCAL_OPER", "no")
INTERVAL = int(E.get("LINK_CHECK_INTERVAL") or 20)
MARGIN = float(E.get("LINK_REHOME_MARGIN_MS") or 30)
ROUNDS = int(E.get("LINK_REHOME_ROUNDS") or 3)
MAX_BACKOFF = int(E.get("LINK_MAX_BACKOFF") or 600)
FAKE = {}
for item in (E.get("LINKD_FAKE_RTT") or "").split(","):
    if "=" in item:
        k, v = item.split("=", 1)
        FAKE[k.strip()] = None if v.strip() in ("down", "") else float(v)


def log(msg):
    print(time.strftime("[%Y-%m-%d %H:%M:%S] linkd: ") + msg, flush=True)


class RPC:
    def __init__(self):
        self.sock, self.buf, self.n = None, b"", 0

    def call(self, method, params=None):
        for attempt in (1, 2):
            try:
                if not self.sock:
                    self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    self.sock.settimeout(10)
                    self.sock.connect(SOCK)
                    self.buf = b""
                self.n += 1
                req = {"jsonrpc": "2.0", "method": method, "params": params or {}, "id": self.n}
                self.sock.sendall((json.dumps(req) + "\n").encode())
                while b"\n" not in self.buf:
                    d = self.sock.recv(65536)
                    if not d:
                        raise OSError("closed")
                    self.buf += d
                line, self.buf = self.buf.split(b"\n", 1)
                resp = json.loads(line)
                if "error" in resp:
                    raise RuntimeError(resp["error"].get("message", str(resp["error"])))
                return resp.get("result")
            except (OSError, ValueError):
                self.sock = None
                if attempt == 2:
                    raise
                time.sleep(1)


def rtt(server):
    """Median TCP connect time to the server port in ms, None if unreachable."""
    if server["id"] in FAKE:
        return FAKE[server["id"]]
    times = []
    for _ in range(3):
        t = time.monotonic()
        try:
            socket.create_connection((server["address"], 7000), timeout=3).close()
            times.append((time.monotonic() - t) * 1000)
        except OSError:
            pass
    return statistics.median(times) if times else None


def main():
    while not os.path.exists(SOCK) or not os.path.exists(TOPO):
        time.sleep(1)
    def load():
        topo = json.load(open(TOPO))
        servers = {s["id"]: s for s in topo["servers"]}
        return (os.path.getmtime(TOPO), topo["me"], topo["role"], servers,
                {s["name"].lower(): s for s in topo["servers"]}, [servers[h] for h in topo["hubs"]])

    mtime, me_id, role, servers, by_name, hubs = load()
    me = servers[me_id]
    rpc = RPC()
    pending = {}          # rehome target -> consecutive rounds it was better
    backoff = {"wait": 0, "until": 0, "last": 0}   # retries of a link that keeps failing
    log(f"{me['name']} ({role}, region {me['region'] or '-'}): autoconnect={AUTOCONNECT} "
        f"optimize={OPTIMIZE} require_local_oper={REQUIRE_OPER} every {INTERVAL}s")
    time.sleep(5)        # let UnrealIRCd settle

    def notify(msg):
        log(msg)
        try:
            rpc.call("log.send", {"msg": f"[linkd] {msg}", "level": "info",
                                  "subsystem": "link", "event_id": "LINKD"})
        except Exception:
            pass

    def connect(target, why, planned=False):
        now = time.time()
        if planned:                 # a move we decided on, not a retry
            backoff["last"] = now
            backoff["to"] = target["name"]
            notify(f"linking {me['name']} to {target['name']}: {why}")
            try:
                rpc.call("server.connect", {"link": target["name"]})
            except Exception as e:
                log(f"connect to {target['name']} failed: {e}")
            return
        if now < backoff["until"]:
            return
        if backoff["last"] and now - backoff["last"] < max(90, INTERVAL * 4):
            # the previous link did not last: wait longer each time
            backoff["wait"] = min(MAX_BACKOFF, max(INTERVAL * 2, backoff["wait"] * 2))
            backoff["until"] = now + backoff["wait"]
            backoff["last"] = 0
            notify(f"link to {backoff.get('to') or target['name']} failed or was cut off soon after linking; "
                   f"next try in {backoff['wait']}s")
            return
        backoff["last"] = now
        backoff["to"] = target["name"]
        notify(f"linking {me['name']} to {target['name']}: {why}")
        try:
            rpc.call("server.connect", {"link": target["name"]})
        except Exception as e:
            log(f"connect to {target['name']} failed: {e}")

    def disconnect(name, why):
        notify(f"unlinking {name} from {me['name']}: {why}")
        try:
            rpc.call("server.disconnect", {"link": name, "reason": f"linkd: {why}"})
        except Exception as e:
            log(f"disconnect of {name} failed: {e}")

    def rehome(old_neighbor, target, why):
        """Moves this server from old_neighbor to target after ROUNDS checks in a row."""
        pending[target["id"]] = pending.get(target["id"], 0) + 1
        for k in list(pending):
            if k != target["id"]:
                del pending[k]
        if pending[target["id"]] < ROUNDS:
            log(f"{why} (check {pending[target['id']]}/{ROUNDS})")
            return
        pending.clear()
        disconnect(old_neighbor, why)
        time.sleep(2)
        connect(target, why, planned=True)

    while True:
        try:
            if os.path.getmtime(TOPO) != mtime:     # scripts/reload.sh changed the topology
                mtime, me_id, role, servers, by_name, hubs = load()
                me = servers[me_id]
                pending.clear()
                log(f"topology reloaded: {me['name']} is a {role}; hubs {', '.join(h['name'] for h in hubs)}")
            listing = rpc.call("server.list") or {}
            uplink = {}
            for s in listing.get("list", []):
                uplink[s["name"].lower()] = (s.get("server") or {}).get("uplink", "").lower()
            my = me["name"].lower()
            neighbors = [n for n, u in uplink.items() if u == my and n != my]
            known = [by_name[n] for n in neighbors if n in by_name]    # ignore services, jupes
            if neighbors and backoff["last"] and time.time() - backoff["last"] > max(90, INTERVAL * 4):
                backoff.update(wait=0, until=0, last=0)    # the link held: back to normal

            def path_neighbor(name):
                """The neighbor through which <name> is reached."""
                seen = 0
                while name in uplink and uplink[name] != my and seen < 64:
                    name, seen = uplink[name], seen + 1
                return name if uplink.get(name) == my else None

            if role == "leaf":
                if REQUIRE_OPER:
                    users = (rpc.call("user.list", {"object_detail_level": 1}) or {}).get("list", [])
                    local_oper = any(u.get("user", {}).get("servername", "").lower() == my and
                                     "o" in (u.get("user", {}).get("modes") or "") for u in users)
                    if not local_oper:
                        pending.clear()
                        time.sleep(INTERVAL)
                        continue
                measured = [(h, rtt(h)) for h in hubs]
                up = [(h, r) for h, r in measured if r is not None]
                best = None
                if up:
                    random.shuffle(up)    # equal hubs: random
                    up.sort(key=lambda hr: (hr[0]["region"] != me["region"] or not me["region"], round(hr[1] / 5)))
                    best = up[0][0]
                hub_nb = [s for s in known if s["role"] == "hub"]
                leaf_nb = [s for s in known if s["role"] == "leaf"]
                if not neighbors:
                    pending.clear()
                    if AUTOCONNECT and best:
                        r = dict((h["id"], v) for h, v in up)[best["id"]]
                        connect(best, f"not linked; best hub ({r:.0f} ms{', same region' if me['region'] and best['region'] == me['region'] else ''})")
                elif hub_nb and OPTIMIZE and best and best["id"] != hub_nb[0]["id"]:
                    cur = hub_nb[0]
                    rc, rb = dict((h["id"], r) for h, r in measured)[cur["id"]], dict((h["id"], r) for h, r in measured)[best["id"]]
                    region_better = me["region"] and best["region"] == me["region"] and cur["region"] != me["region"]
                    if region_better or rc is None or rc - rb > MARGIN:
                        rehome(cur["name"], best, f"{best['name']} is closer than {cur['name']} "
                               f"({rb:.0f} ms vs {'down' if rc is None else f'{rc:.0f} ms'}"
                               f"{', same region' if region_better else ''})")
                    else:
                        pending.clear()
                elif leaf_nb and not hub_nb and OPTIMIZE and best:
                    # emergency leaf-to-leaf link while hubs were down: go back to a hub
                    rehome(leaf_nb[0]["name"], best, f"hub {best['name']} is back: leaving the emergency link to {leaf_nb[0]['name']}")
                else:
                    pending.clear()

            else:  # hub
                idx = [h["id"] for h in hubs].index(me_id)
                higher = [h for h in hubs[:idx] if rtt(h) is not None]
                target = higher[0] if higher else None
                if not target:
                    pending.clear()
                elif target["id"] in [s["id"] for s in known]:
                    pending.clear()
                elif target["name"].lower() not in uplink:
                    pending.clear()
                    if AUTOCONNECT:
                        connect(target, f"higher-priority hub {target['name']} is up and not on the network")
                elif OPTIMIZE:
                    via = path_neighbor(target["name"].lower())
                    if via:
                        rehome(via, target, f"core hub {target['name']} is reached through {via}: linking to it directly")
        except Exception as e:
            log(f"check failed: {e}")
        time.sleep(INTERVAL)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
