#!/usr/bin/env python3
"""
mail_test.py - e-mail sending and receiving through the bundled Mailpit inbox.

Needs services running with MAIL_MODE=smtp, SMTP_HOST=mailpit, SMTP_PORT=1025,
SMTP_TLS=off, and Mailpit up (docker compose --profile mail up -d mailpit).
Run it with test/mail_test.sh, which sets that up for the test and puts your
mail settings back afterwards.

Checks: NS REGISTER no longer shows the password on IRC; the "Your AUTH
password" and "Welcome" mails arrive, from MAIL_FROM, to the registered
address; the password read from the mail works for AUTH; and memos are
forwarded by mail with MS SET EMAILFWD ON.
"""
import json, urllib.parse, urllib.request
from irctest import *

wait_for_services()

E = os.environ
MAILPIT = E.get("MAILPIT_URL") or "http://mailpit:8025"
DOMAIN = E.get("NETWORK_DOMAIN") or "galaxynet.org"
NET = E.get("NETWORK_NAME") or "GalaxyNet"
FROM = (E.get("MAIL_FROM") or f"pulsar@{DOMAIN}").lower()


def api(path):
    with urllib.request.urlopen(MAILPIT + path, timeout=10) as r:
        return json.load(r)


def inbox(to, want, secs=40):
    """messages to <to>; waits until there are at least <want>"""
    end = time.time() + secs
    msgs = []
    while time.time() < end:
        msgs = api("/api/v1/search?query=" + urllib.parse.quote(f'to:"{to}"')).get("messages", [])
        if len(msgs) >= want:
            break
        time.sleep(2)
    return msgs


print("== Mailpit is reachable")
try:
    info = api("/api/v1/info")
    check(f"Mailpit {info.get('Version', '?')} answers at {MAILPIT}", True)
except Exception as e:
    check(f"Mailpit answers at {MAILPIT}", False, str(e))
    finish()

print("== NS REGISTER sends the password by mail")
nick = "mail" + RUN
addr = f"{nick}@{DOMAIN}"
c = Client(nick, args.leaf)
r = ask(c, "NS", f"REGISTER {addr}", r"mail|registered")
check("the password is not shown on IRC", "password is" not in r.lower(), r)

msgs = inbox(addr, 2)
subjects = [m.get("Subject", "") for m in msgs]
check("two mails arrive for the new nick", len(msgs) >= 2, str(subjects))
auth_msg = next((m for m in msgs if "AUTH password" in m.get("Subject", "")), None)
check('"Your AUTH password" arrives', auth_msg is not None, str(subjects))
check(f'"Welcome to {NET}!" arrives', any(s == f"Welcome to {NET}!" for s in subjects), str(subjects))

pw = None
if auth_msg:
    full = api(f"/api/v1/message/{auth_msg['ID']}")
    sender = (full.get("From") or {}).get("Address", "").lower()
    check(f"sent from {FROM}", sender == FROM, sender)
    to = [t.get("Address", "").lower() for t in full.get("To") or []]
    check(f"sent to {addr}", addr.lower() in to, str(to))
    m = re.search(r"AUTH password is:\s*(\S+)", full.get("Text", ""))
    check("the mail contains the password", m is not None, full.get("Text", "")[:300])
    pw = m.group(1) if m else None
    check("the mail says how to log in", f"AUTH {nick} " in full.get("Text", ""), full.get("Text", "")[:300])

print("== the password from the mail works")
if pw:
    auth(c, pw)

print("== memos forwarded by mail")
ask(c, "MS", "SET EMAILFWD ON", r".")
other = Client("mfrom" + RUN, args.leaf)
ask(other, "MS", f"NOTE {nick} hello by mail {RUN}", r"sent|memo")
c.send("QUIT :bye")
msgs = inbox(addr, 3)
memo = [m for m in msgs if "AUTH password" not in m.get("Subject", "") and not m.get("Subject", "").startswith("Welcome")]
ok = False
for m in memo:
    full = api(f"/api/v1/message/{m['ID']}")
    ok = ok or f"hello by mail {RUN}" in full.get("Text", "")
check("a memo is forwarded by mail", ok, str([m.get("Subject") for m in memo]))

finish()
