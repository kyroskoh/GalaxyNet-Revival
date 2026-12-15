#!/bin/sh
# docs-invite.sh - invite links to the website's protected pages (the operations
# runbooks under /guides/). An invite opens the pages it names until it expires.
#
#   scripts/docs-invite.sh password                       make OPS_DOCS_PASSWORD in secrets/galaxynet.env (once)
#   scripts/docs-invite.sh new [--ttl 7d] [--page <slug>[,<slug>]|all]
#                                                         add an invite and print its link (default: 7d, all)
#   scripts/docs-invite.sh link <id>                      print an invite's link again
#   scripts/docs-invite.sh list                           the invites, and whether they are still open
#   scripts/docs-invite.sh revoke <id>                    withdraw an invite
#   scripts/docs-invite.sh prune                          remove the expired invites from the list
#
# The list is web/src/data/invites.json: ids, expiry times and pages, no secrets.
# A link's secret is made from OPS_DOCS_PASSWORD, which must be the same here and
# in the Pages workflow's secret. Commit and push the list after a change: a link
# works once the website is rebuilt with it, and a revoked or expired one stops
# opening the rebuilt pages (the site is rebuilt every day, which also drops
# expired invites). The browser also refuses an expired link.
set -eu
cd "$(dirname "$0")/.."
LIST=web/src/data/invites.json
SECRETS=secrets/galaxynet.env
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac
[ -f "$ENVFILE" ] && . "$ENVFILE"; . ./scripts/network-defaults.sh; set +a
pw() {
	[ -n "${OPS_DOCS_PASSWORD:-}" ] && { printf '%s' "$OPS_DOCS_PASSWORD"; return; }
	[ -f "$SECRETS" ] && sed -n 's/^OPS_DOCS_PASSWORD=//p' "$SECRETS" | tail -1 | sed "s/^[\"']//; s/[\"']\$//"
}
cmd=${1:-list}; [ $# -gt 0 ] && shift
if [ "$cmd" = password ]; then
	if [ -n "$(pw)" ]; then echo "OPS_DOCS_PASSWORD is already set in $SECRETS"; exit 0; fi
	p=$(head -c 24 /dev/urandom | base64 | tr -d '/+=\n' | cut -c1-28)
	mkdir -p secrets; printf 'OPS_DOCS_PASSWORD=%s\n' "$p" >> "$SECRETS"; chmod 600 "$SECRETS"
	echo "Made OPS_DOCS_PASSWORD in $SECRETS: $p"
	echo "Put the same value in the repository's Actions secret OPS_DOCS_PASSWORD (Settings > Secrets and variables > Actions),"
	echo "or: gh secret set OPS_DOCS_PASSWORD < <(printf %s '$p')   then rebuild the website. Copy secrets/ to the other machines (sync-secrets.sh)."
	exit 0
fi
P=$(pw)
[ -n "$P" ] || { echo "No OPS_DOCS_PASSWORD (in $SECRETS or the environment): run scripts/docs-invite.sh password" >&2; exit 1; }
OPS_DOCS_PASSWORD=$P SITE="https://${WEBSITE_URL}" exec python3 - "$LIST" "$cmd" "$@" <<'PY'
import base64, datetime as dt, hashlib, hmac, json, os, re, secrets, sys
path, cmd, args = sys.argv[1], sys.argv[2], sys.argv[3:]
pw, site = os.environ["OPS_DOCS_PASSWORD"].encode(), os.environ["SITE"].rstrip("/")
# the protected guides, from the website's list (web/src/lib/guide-list.mjs)
PAGES = re.findall(r'slug: "([^"]+)"[^}]*protected: true', open("web/src/lib/guide-list.mjs").read())
try:
    invites = json.load(open(path))
except (OSError, ValueError):
    invites = []
now = dt.datetime.now(dt.timezone.utc)
def save():
    with open(path, "w") as f:
        json.dump(invites, f, indent=2); f.write("\n")
def secret(i):
    d = hmac.new(pw, f"galaxynet-docs-invite|{i['id']}|{i['expires']}|{i['pages']}".encode(), hashlib.sha256).digest()
    return base64.urlsafe_b64encode(d).rstrip(b"=").decode()
def link(i):
    page = "" if i["pages"] == "all" or "," in i["pages"] else f"{i['pages']}/"
    return f"{site}/guides/{page}#invite={i['id']}.{secret(i)}"
def expired(i):
    return dt.datetime.fromisoformat(i["expires"].replace("Z", "+00:00")) <= now
def find(id_):
    for i in invites:
        if i["id"] == id_: return i
    sys.exit(f"no invite {id_}: see docs-invite.sh list")
def opt(name, default):
    return args[args.index(name) + 1] if name in args and args.index(name) + 1 < len(args) else default
if cmd == "new":
    m = re.fullmatch(r"(\d+)([mhdw])", opt("--ttl", "7d"))
    if not m: sys.exit("--ttl: a number and m, h, d or w (30m, 12h, 7d, 2w)")
    ttl = dt.timedelta(**{{"m": "minutes", "h": "hours", "d": "days", "w": "weeks"}[m[2]]: int(m[1])})
    pages = opt("--page", "all")
    if pages != "all":
        bad = [p for p in pages.split(",") if p not in PAGES]
        if bad: sys.exit(f"--page: {', '.join(bad)} is not a protected page; one or more of {', '.join(PAGES)}, or all")
    i = {"id": secrets.token_hex(4), "expires": (now + ttl).replace(microsecond=0).isoformat().replace("+00:00", "Z"), "pages": pages}
    invites.append(i); save()
    print(f"invite {i['id']}: {pages}, until {i['expires']}")
    print(link(i))
    print("Commit and push web/src/data/invites.json; the link works once the website is rebuilt.")
elif cmd == "link":
    print(link(find(args[0] if args else sys.exit("usage: docs-invite.sh link <id>"))))
elif cmd == "list":
    if not invites: print("no invites")
    for i in invites:
        print(f"{i['id']}  {i['pages']:<30}  until {i['expires']}  {'expired' if expired(i) else 'open'}")
elif cmd == "revoke":
    i = find(args[0] if args else sys.exit("usage: docs-invite.sh revoke <id>"))
    invites.remove(i); save(); print(f"revoked {i['id']}: commit and push the list, and it stops opening the rebuilt pages")
elif cmd == "prune":
    n = len(invites); invites[:] = [i for i in invites if not expired(i)]; save(); print(f"removed {n - len(invites)} expired invite(s)")
else:
    sys.exit("usage: docs-invite.sh password | new [--ttl 7d] [--page <slug>|all] | link <id> | list | revoke <id> | prune")
PY
