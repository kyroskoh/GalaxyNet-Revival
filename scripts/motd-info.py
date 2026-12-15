#!/usr/bin/env python3
"""motd-info.py - values for the MOTD (scripts/gen-unreal-motd.sh).

  motd-info.py admins <id>     the server's opers from the website's
                               web/src/data/opers.json: "Kyros, Mei"
  motd-info.py network         the network-wide opers: "Kyros (Network admin)"
  motd-info.py contact <id>    who to mail about the server: its opers' addresses,
                               else the network-wide opers', else ADMIN_EMAIL. An
                               oper's address is "email" in opers.json, else
                               <nick>@NETWORK_DOMAIN (Kyros: kyros@galaxynet.cc)
  motd-info.py channels        the website's channels (web/src/data/channels.json),
                               one per line: " /join #Cservice   Live help ..."
  motd-info.py location <env>  where this machine is, from a GeoIP lookup of its
                               public address (MOTD_GEOIP_URL), kept for 7 days
                               in MOTD_GEOIP_CACHE; <env>, the .env location,
                               when MOTD_LOCATION=env or the lookup fails
Prints nothing when there is nothing to show.
"""
import json, os, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))


def webdata(name, empty):
    """web/src/data/<name>: in a container the project is at /galaxynet/project."""
    for p in (f"/galaxynet/project/web/src/data/{name}",
              os.path.join(HERE, "..", "web", "src", "data", name)):
        try:
            with open(p) as f:
                return json.load(f)
        except (OSError, ValueError):
            continue
    return empty


def opers():
    return webdata("opers.json", {})


def email(m):
    if m.get("email"):
        return m["email"]
    nick = m.get("nick", "").lower()
    return f"{nick}@{os.environ.get('NETWORK_DOMAIN', 'galaxynet.cc')}" if nick else ""


def contact(sid):
    o = opers()
    for group in (o.get("servers", {}).get(sid), o.get("network")):
        found = [e for e in dict.fromkeys(email(m) for m in group or []) if e]
        if found:
            return ", ".join(found)
    return os.environ.get("ADMIN_EMAIL", "")


def channels():
    rows = []
    for c in webdata("channels.json", []):
        # "env": a channel set in .env (HELP_CHANNEL); "name": a fixed one (#Help)
        name = c.get("name") or os.environ.get(c.get("env", ""), "")
        if name:
            rows.append((f"/join {name}", c.get("line", "")))
    w = max((len(a) for a, _ in rows), default=0)
    return "\n".join(f" {a.ljust(w)}   {b}".rstrip() for a, b in rows)


def names(members, with_role=False):
    out = []
    for m in members or []:
        n = m.get("nick", "")
        if n:
            out.append(f"{n} ({m['role']})" if with_role and m.get("role") else n)
    return ", ".join(out)


def location(fallback):
    if os.environ.get("MOTD_LOCATION", "geoip") != "geoip":
        return fallback
    cache = os.environ.get("MOTD_GEOIP_CACHE", "/opt/unrealircd/data/motd-location.json")
    url = os.environ.get("MOTD_GEOIP_URL") or "https://ipwho.is/"
    old = None
    try:
        with open(cache) as f:
            old = json.load(f)
        if old.get("url") == url and time.time() - old.get("at", 0) < 7 * 86400 and old.get("place"):
            return old["place"]
    except (OSError, ValueError):
        pass
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "galaxynet-motd", "Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=5) as r:
            d = json.load(r)
        if d.get("success") is False:
            raise ValueError(d.get("message", "lookup refused"))
        city, region, country = d.get("city", ""), d.get("region", ""), d.get("country", "")
        # ipwho.is gives the country's name; ipinfo.io only its code (CA): then the region too
        parts = [city, country] if len(country) > 2 else [city, region, country]
        place = ", ".join(dict.fromkeys(p for p in parts if p))
        if not place:
            raise ValueError("no city or country in the answer")
        try:
            with open(cache + ".new", "w") as f:
                json.dump({"url": url, "at": time.time(), "place": place}, f)
            os.replace(cache + ".new", cache)
        except OSError:
            pass
        return place
    except Exception as e:  # no network, a refused lookup: an older answer, else .env
        print(f"motd-info.py: GeoIP lookup failed ({e}): using " + ("the last answer" if old and old.get("place") else ".env"), file=sys.stderr)
        return (old or {}).get("place") or fallback


def main(a):
    if len(a) >= 2 and a[0] == "admins":
        print(names(opers().get("servers", {}).get(a[1])))
    elif a[:1] == ["network"]:
        print(names(opers().get("network"), with_role=True))
    elif len(a) >= 2 and a[0] == "contact":
        print(contact(a[1]))
    elif a[:1] == ["channels"]:
        print(channels())
    elif a[:1] == ["location"]:
        print(location(a[1] if len(a) > 1 else ""))
    else:
        sys.exit(__doc__)


main(sys.argv[1:])
