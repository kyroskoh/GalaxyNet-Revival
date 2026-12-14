#!/usr/bin/env python3
"""
GalaxyNet revival - every services command, checked and recorded.

Walks through each command of the command reference (README, and the website's
web/src/data/commands.ts) for NS, Q, MS and NOVA, as the right person: a user,
a channel owner, someone with too little access, or staff. Each reply is
checked against what the reference promises.

With --record FILE it also writes what services answered, as JSON, with the
test's nicks swapped for sample ones (Mei, Wei, ...). web/scripts/shots.mjs
turns that file into screenshots and the website's services page shows it.

Usage:
  python3 commands_test.py --leaf HOST:PORT --hub OTHER_LEAF:PORT --oper-pass PASSWORD [--record /out/replies.json]
"""
import json, sys

# --record is ours; irctest parses the rest
RECORD = ""
if "--record" in sys.argv:
    i = sys.argv.index("--record")
    RECORD = sys.argv[i + 1]
    del sys.argv[i:i + 2]

from irctest import *  # noqa: E402

wait_for_services()

shots = []        # what each command looked like
SERVICES_NICKS = ("NS", "Q", "MS", "NOVA", "OS", "NS2", "Q2", "MS2", "NOVA2")


def rec(key, c, svc, text, expect, target=None, secs=1.5):
    """ask(), and keep the exchange as it would look in a client"""
    c.msg(target or svc, text)
    raw = c.drain(secs)
    out = []
    for l in raw:
        m = re.match(r":(\S+?)!\S+ (NOTICE|PRIVMSG) (\S+) :(.*)", l)
        if m and m.group(1) in SERVICES_NICKS and m.group(3).lower() == c.nick.lower():
            out.append({"from": m.group(1), "kind": m.group(2).lower(), "text": m.group(4)})
            continue
        m = re.match(r":(\S+?)!\S+ MODE (#\S+) (.+)", l)
        if m:
            out.append({"from": m.group(1), "kind": "mode", "text": f"{m.group(1)} sets mode: {m.group(3)}", "chan": m.group(2)})
            continue
        m = re.match(r":(\S+?)!\S+ TOPIC (#\S+) :(.*)", l)
        if m:
            out.append({"from": m.group(1), "kind": "mode", "text": f"{m.group(1)} changes topic to '{m.group(3)}'", "chan": m.group(2)})
            continue
        m = re.match(r":(\S+?)!\S+ (KICK) (#\S+) (\S+) :(.*)", l)
        if m:
            out.append({"from": m.group(1), "kind": "mode", "text": f"{m.group(4)} was kicked by {m.group(1)} ({m.group(5)})", "chan": m.group(3)})
            continue
        m = re.match(r":(\S+?)!\S+ (INVITE) (\S+) :?(#\S+)", l)
        if m:
            out.append({"from": m.group(1), "kind": "mode", "text": f"{m.group(1)} invites you to join {m.group(4)}", "chan": m.group(4)})
    joined = " | ".join(o["text"] for o in out)
    ok = re.search(expect, joined, re.I) is not None
    check(f"{c.nick}: /msg {target or svc} {text}", ok, joined[:300])
    shots.append({"key": key, "who": c.nick, "to": target or svc, "send": text, "replies": out})
    return joined


def reg(c, email):
    r = rec("NS REGISTER", c, "NS", f"REGISTER {email}", r"password is")
    m = re.search(r"password is \x02?(\S+?)\x02? ", r)
    return m.group(1) if m else None


def login(c, pw, key="NS AUTH"):
    rec(key, c, "NS", f"AUTH {c.nick} {pw}", r"password accepted", target=f"NS@{SERVICES}")


def joinchan(c, chan):
    c.send(f"JOIN {chan}")
    c.wait(r" 366 ")
    c.drain(0.5)


def staff_login():
    """a network admin (the test oper cstaff, added by commands_test.sh) with
    services rights; lifts the services session limit for the test's IP"""
    # services know an oper by its account, so the nick is the oper's name
    name = os.environ["TEST_STAFF_NAME"]
    c = Client(name, args.hub_tls or hp(args.hub)[0] + ":6697", tls=True)
    c.msg("NS", f"REGISTER {name}.{RUN}@galaxynet.cc")
    c.drain(1.5)
    c.send(f"OPER {name} {os.environ['TEST_STAFF_PASS']}")
    check(f"staff: /oper {name}", c.wait(r" 381 ", 5) is not None)
    c.drain(2)
    c.send(f"USERIP {c.nick}")
    ip = (c.wait(r" 340 ", 5) or "").rsplit("@", 1)[-1].strip()
    ask(c, "OS", f"EXCEPTION ADD +1h {ip} 50 commands test", r"added|already|set to|updated")
    return c


oper = staff_login()

# ---------------------------------------------------------------- services2
print("== services and services2: each bot on its own server")
SERVICES2 = os.environ.get("SERVICES2_NAME") or "services2." + (os.environ.get("NETWORK_DOMAIN") or "galaxynet.cc")
ON2 = (os.environ.get("SERVICES2_BOTS", "MS NOVA") or "").split()
# (users don't see which server a service is on; opers do)
oper.drain(0.5)
for bot in ("NS", "Q", "MS", "NOVA"):
    oper.send(f"WHOIS {bot}")
    line = oper.wait(rf" 312 \S+ {bot} ", 5) or ""
    home = SERVICES2 if (ON2 and bot in ON2) else SERVICES
    check(f"{bot} sits on {home}", f" {home} " in line + " ", line)
oper.send("LINKS")
links = " ".join(oper.drain(2))
check(f"{SERVICES2} is linked", (not ON2) or SERVICES2 in links, links[-300:])
if "MS" in ON2:   # MS@services2 reaches MS, as NS@services reaches NS
    ask(oper, "MS", "LIST", r"memo", target=f"MS@{SERVICES2}")

print("== twins: NS2, Q2, MS2 and NOVA2 sit on the other server")
TWINS = (os.environ.get("SERVICES_TWINS", "NS Q MS NOVA") or "").split()
SUFFIX = os.environ.get("SERVICES_TWIN_SUFFIX") or "2"
for bot in TWINS:
    twin = bot + SUFFIX
    oper.send(f"WHOIS {twin}")
    line = oper.wait(rf" 312 \S+ {twin} ", 5) or ""
    home = SERVICES if (ON2 and bot in ON2) else SERVICES2
    check(f"{twin} sits on {home}", f" {home} " in line + " ", line)

# ---------------------------------------------------------------- NS
print("== NS")
mei = Client("mei" + RUN, args.leaf)
rec("NS REGISTER free mail", mei, "NS", "REGISTER mei@gmail.com", r"free e-mail provider")
mpw = reg(mei, f"mei{RUN}@singnet.com.sg")
mei.send("QUIT :back soon")
time.sleep(1)
mei = Client("mei" + RUN, args.leaf)
mei.drain(1)
rec("NS AUTH wrong", mei, "NS", f"AUTH mei{RUN} notmypassword", r"incorrect", target=f"NS@{SERVICES}")
login(mei, mpw)
rec("NS WHOAMI", mei, "NS", "WHOAMI", r"mei" + RUN)
rec("NS INFO", mei, "NS", f"INFO mei{RUN}", r"registered")
newpw = "Kopi" + RUN + "Peng"
rec("NS PASS", mei, "NS", f"PASS {mpw} {newpw}", r"changed")
rec("NS PASS wrong", mei, "NS", f"PASS wrongpass {newpw}x", r"incorrect|wrong|denied")
mpw = newpw

# supporters and other people, on the other leaf
sups, suppw = [], {}
for i in range(1, 7):
    s = Client(f"sup{i}x{RUN}", args.hub)
    s.msg("NS", f"REGISTER sup{i}.{RUN}@nus.edu.sg")
    r = " ".join(s.notices_from("NS", 1.5))
    m = re.search(r"password is \x02?(\S+?)\x02? ", r)
    suppw[s.nick] = m.group(1) if m else ""
    sups.append(s)
wei = Client("wei" + RUN, args.hub)
wpw = reg(wei, f"wei{RUN}@starhub.net.sg")
ling = Client("ling" + RUN, args.leaf)
lpw = reg(ling, f"ling{RUN}@pacific.net.sg")

# NS PERM (user side)
rec("NS PERM STATUS", mei, "NS", "PERM STATUS", r"expires on")
rec("NS PERM APPLY", mei, "NS", "PERM APPLY I host the Friday quiz in #Singapore", r"applied|application|received|sent")
rec("NS PERM STATUS pending", mei, "NS", "PERM STATUS", r"pending|applied|application")
rec("NS PERM CANCEL", mei, "NS", "PERM CANCEL", r"cancel|withdrawn")
rec("NS PERM APPLY", mei, "NS", "PERM APPLY I host the Friday quiz in #Singapore", r"applied|application|received|sent")
rec("NS PERM APPLY", ling, "NS", "PERM APPLY Gazette editor", r"applied|application|received|sent")
# NS PERM (staff side)
rec("NS PERM LIST", oper, "NS", "PERM LIST", r"mei" + RUN)
rec("NS PERM APPROVE", oper, "NS", f"PERM APPROVE mei{RUN} Quiz host", r"approved|never expire|no.?expire")
rec("NS PERM REJECT", oper, "NS", f"PERM REJECT ling{RUN} Apply again once the Gazette is out", r"rejected|turned down")
rec("NS PERM ADD", oper, "NS", f"PERM ADD wei{RUN} Network bot owner", r"never expire|no.?expire|added")
rec("NS PERM DEL", oper, "NS", f"PERM DEL wei{RUN} No longer needed", r"expire|removed")
rec("NS PERM LIST user denied", mei, "NS", "PERM LIST", r"denied|permission|not allowed|privilege")
rec("NS PERM STATUS approved", mei, "NS", "PERM STATUS", r"never expire")

# NS REMOVE: kick an impostor off a nick
victim = sups[5]
vnick, vpw = victim.nick, suppw[victim.nick]
victim.send("QUIT :bye")
time.sleep(1)
imp = Client(vnick, args.leaf)
owner = Client("own" + RUN, args.hub)
rec("NS REMOVE", owner, "NS", f"REMOVE {vnick} {vpw}", r"regained control")
check("the impostor lost the nick", imp.wait(rf"NICK :?Guest|KILL {vnick}|Closing Link", 5) is not None)
victim = Client(vnick, args.hub)
victim.msg(f"NS@{SERVICES}", f"AUTH {vnick} {vpw}")
victim.drain(1)
sups[5] = victim

# ---------------------------------------------------------------- NOVA
print("== NOVA")
chan = "#sg" + RUN
joinchan(mei, chan)
rec("NOVA REGISTER too few", mei, "NOVA", f"REGISTER {chan} {sups[0].nick} {sups[1].nick}", r"MUST include 6")
rec("NOVA REGISTER", mei, "NOVA", f"REGISTER {chan} " + " ".join(s.nick for s in sups), r"has been submitted")
rec("NOVA STATUS", mei, "NOVA", "STATUS", r"pending review")
rec("NOVA LIST", oper, "NOVA", "LIST", re.escape(chan))
rec("NOVA APPROVE", oper, "NOVA", f"APPROVE {chan}", r"registered to")
check("the applicant is told", mei.wait(r":NOVA!\S+ (NOTICE|PRIVMSG) \S+ :.*Congratulations", 5) is not None)

# a second application: cancelled; a third: rejected
chan2, chan3 = "#makan" + RUN, "#kopi" + RUN
joinchan(wei, chan2)
wei.msg("NOVA", f"REGISTER {chan2} " + " ".join(s.nick for s in sups))
wei.drain(1.5)
rec("NOVA CANCEL", wei, "NOVA", "CANCEL", r"cancel|withdrawn")
joinchan(ling, chan3)
ling.msg("NOVA", f"REGISTER {chan3} " + " ".join(s.nick for s in sups))
ling.drain(1.5)
rec("NOVA REJECT", oper, "NOVA", f"REJECT {chan3} Supporters must use the channel", r"rejected")
rec("NOVA STATUS rejected", ling, "NOVA", "STATUS", r"reject|no (pending )?application|none")
rec("NOVA LIST user denied", mei, "NOVA", "LIST", r"denied|permission|not allowed|privilege")
rec("NOVA FORCEREGISTER", oper, "NOVA", f"FORCEREGISTER #fz{RUN} #fy{RUN} wei{RUN}", r"2 of 2 channel\(s\) registered to")
rec("NOVA FORCEREGISTER user denied", mei, "NOVA", f"FORCEREGISTER #fx{RUN} mei{RUN}", r"denied|permission|not allowed|privilege")

# ---------------------------------------------------------------- Q
print("== Q")
joinchan(wei, chan)
joinchan(ling, chan)
rec("Q CHANINFO", ling, "Q", f"CHANINFO {chan}", r"mei" + RUN)
rec("Q ACCESS", mei, "Q", f"ACCESS {chan}", r"\b500\b")
rec("Q ADD", mei, "Q", f"ADD {chan} wei{RUN} 100", r"added|level 100")
rec("Q ADD too high", wei, "Q", f"ADD {chan} ling{RUN} 100", r"Access denied")
rec("Q LIST", mei, "Q", f"LIST {chan}", "wei" + RUN)
rec("Q CHECK", mei, "Q", f"CHECK {chan} wei{RUN}", r"\b100\b")
rec("Q GACCESS", wei, "Q", "GACCESS", chan)
rec("Q OPME", wei, "Q", f"OPME {chan}", rf"\+o wei{RUN}")
rec("Q DEOPME", wei, "Q", f"DEOPME {chan}", rf"-o wei{RUN}")
rec("Q OPME all", wei, "Q", "OPME", r"Opped you on \d+ channel")
rec("Q VOICEME", wei, "Q", f"VOICEME {chan}", rf"\+v wei{RUN}")
rec("Q VOICE", wei, "Q", f"VOICE {chan} ling{RUN}", rf"\+v ling{RUN}")
rec("Q CHTOPIC", wei, "Q", f"CHTOPIC {chan} Kopi, quiz nights and old friends", r"Kopi, quiz nights")
rec("Q OP denied", wei, "Q", f"OP {chan} ling{RUN}", r"Access denied")
rec("Q CHLV", mei, "Q", f"CHLV {chan} wei{RUN} 200", r"modified|level")
rec("Q OP", wei, "Q", f"OP {chan} ling{RUN}", rf"\+o ling{RUN}")
rec("Q DEOP", wei, "Q", f"DEOP {chan} ling{RUN}", rf"-o ling{RUN}")
rec("Q DEOP higher", wei, "Q", f"DEOP {chan} mei{RUN}", r"Access denied")
rec("Q BAN", wei, "Q", f"BAN {chan} *!*@flood.example.com", r"\+b \*!\*@flood")
rec("Q BANS", wei, "Q", f"BANS {chan}", r"flood\.example\.com")
spam = Client("spam" + RUN, args.leaf)
joinchan(spam, chan)
wei.msg("Q", f"BAN {chan} spam{RUN}")
wei.drain(1)
rec("Q UNBAN", wei, "Q", f"UNBAN {chan} spam{RUN}", r"-b ")
spam.drain(1)
joinchan(spam, chan)   # the ban kicked it; back in for KICK
wei.drain(0.5)
rec("Q KICK", wei, "Q", f"KICK {chan} spam{RUN} No adverts here", rf"kicked")
joinchan(spam, chan)
rec("Q KICKBAN", wei, "Q", f"KICKBAN {chan} spam{RUN} Adverts again", r"\+b|kicked")
rec("Q PBAN denied", wei, "Q", f"PBAN {chan} *!*@spam.example.com", r"Access denied")
rec("Q PBAN", mei, "Q", f"PBAN {chan} *!*@spam.example.com Advertising", r"added to .*(autokick|AKICK)")
rec("Q PBANS", mei, "Q", f"PBANS {chan}", r"spam\.example\.com")
rec("Q UNPBAN", mei, "Q", f"UNPBAN {chan} *!*@spam.example.com", r"deleted")
rec("Q CLEARBANS", mei, "Q", f"CLEARBANS {chan}", r"-b|clear|0 ban|no ban")
rec("Q CLEARVOICE", mei, "Q", f"CLEARVOICE {chan}", r"-v|clear")
rec("Q CLEAROPS", mei, "Q", f"CLEAROPS {chan}", r"-o|clear")
rec("Q CLEARMODES", mei, "Q", f"CLEARMODES {chan}", r"clear|mode")
rec("Q CLEAR", mei, "Q", f"CLEAR {chan}", r"clear|mode")
rec("Q AOP denied", wei, "Q", f"AOP {chan} wei{RUN} ON", r"Access denied")
rec("Q AOP", mei, "Q", f"AOP {chan} wei{RUN} ON", r"Auto-op .* is now .*ON")
mei.msg("Q", f"ADD {chan} ling{RUN} 50")
mei.drain(1)
rec("Q AVOICE", mei, "Q", f"AVOICE {chan} ling{RUN} ON", r"Auto-voice .* is now .*ON")
wei.send(f"PART {chan}")
wei.drain(1)
wei.send(f"JOIN {chan}")
check("AOP: wei is opped on rejoin", wei.wait(rf"MODE {chan} \+o wei{RUN}", 5) is not None)
mei.drain(0.5)
rec("Q DEOPNU", mei, "Q", f"DEOPNU {chan}", r"deop|-o|nobody|0 ")
rec("Q SET CHANINFO", mei, "Q", f"SET {chan} CHANINFO Singapore chat, since 1996", r"description|changed|set")
rec("Q SET STRICTTOPIC", mei, "Q", f"SET {chan} STRICTTOPIC ON", r"on|now|set")
rec("Q SET DEFTOPIC", mei, "Q", f"SET {chan} DEFTOPIC Welcome to {chan}", r"topic|set|changed")
rec("Q SET DEFMODE", mei, "Q", f"SET {chan} DEFMODE +ntk kopi", r"mode|set|changed")
rec("Q SET STRICTOPS", mei, "Q", f"SET {chan} STRICTOPS ON", r"on|now|set")
rec("Q SET NOOP", mei, "Q", f"SET {chan} NOOP OFF", r"off|now|set")
rec("Q KEY", ling, "Q", f"KEY {chan}", r"kopi|key")
spam.drain(1)
rec("Q KEY denied", spam, "Q", f"KEY {chan}", r"denied|logged in")
ling.send(f"PART {chan}")
ling.drain(1)
rec("Q INVITE", ling, "Q", f"INVITE {chan}", r"invit")
joinchan(ling, f"{chan} kopi")
rec("Q STATUS", mei, "Q", f"STATUS {chan}", rf"Owner +: mei{RUN}")
rec("Q CYCLE", mei, "Q", f"CYCLE {chan}", r"Cycled")
rec("Q SET CHANNOTELVL", mei, "Q", f"SET {chan} CHANNOTELVL 50", r"50|set|changed")
rec("Q CHANNOTELVL", mei, "Q", f"CHANNOTELVL {chan} 100", r"100|set|changed")
rec("Q SET NOCHANNOTES", mei, "Q", f"SET {chan} NOCHANNOTES OFF", r"channel notes")
rec("Q CHANSUP", ling, "Q", "CHANSUP OFF", r"off|no longer|support")
rec("Q CHANSUP on", ling, "Q", "CHANSUP ON", r"on|may|support")
rec("Q REMOVE", mei, "Q", f"REMOVE {chan} ling{RUN}", r"removed|deleted")
rec("Q REMOVEME", wei, "Q", f"REMOVEME {chan}", r"removed")

# ---------------------------------------------------------------- twins
print("== twins answer like their bots")
if TWINS:
    rec(f"Q{SUFFIX} CHANINFO", mei, f"Q{SUFFIX}", f"CHANINFO {chan}", r"mei" + RUN)
    rec(f"Q{SUFFIX} ACCESS", mei, f"Q{SUFFIX}", f"ACCESS {chan}", r"\b500\b")
    rec(f"NS{SUFFIX} WHOAMI", mei, f"NS{SUFFIX}", "WHOAMI", r"mei" + RUN)
    rec(f"NOVA{SUFFIX} STATUS", wei, f"NOVA{SUFFIX}", "STATUS", r"application|pending|no ")
    # Q leaves the channel: Q2 stands in within 15 seconds, and leaves when Q is back
    oper.send(f"SAPART Q {chan}")
    stood = mei.wait(rf":Q{SUFFIX}!\S+ JOIN :?{re.escape(chan)}", 25)
    if stood is None:
        mei.send(f"NAMES {chan}")
        names = mei.wait(r" 353 ", 5) or ""
        check("Q is still in the channel (services keep it there)", re.search(r"[@ :~&]Q\b", names) is not None, names)
    else:
        check(f"Q{SUFFIX} stands in when Q is not in the channel", True)
        mei.msg("Q", f"CYCLE {chan}")   # brings Q back in
        check(f"Q{SUFFIX} leaves when Q is back", mei.wait(rf":Q{SUFFIX}!\S+ PART {re.escape(chan)}", 25) is not None)
    mei.drain(1)

# ---------------------------------------------------------------- MS
print("== MS")
ling.send("QUIT :later")
time.sleep(1)
rec("MS NOTE", mei, "MS", f"NOTE ling{RUN} Jom makan after the quiz?", r"sent")
ling = Client("ling" + RUN, args.leaf)
login(ling, lpw, key="NS AUTH memo waiting")
listing = rec("MS LIST", ling, "MS", "LIST", r"mei" + RUN)
m = re.search(r"(\d+)\s+mei" + RUN, listing, re.I)
n = m.group(1) if m else "1"
rec("MS READ", ling, "MS", f"READ {n}", r"Jom makan")
rec("MS ERASE", ling, "MS", f"ERASE {n}", r"deleted")
rec("MS NOTE channel", mei, "MS", f"NOTE {chan} Quiz moves to 9pm this Friday", r"sent")
rec("MS EMAIL", mei, "MS", f"EMAIL mei{RUN}@starhub.net.sg", r"code has been sent|cannot send mail")
rec("MS SET EMAILFWD", mei, "MS", "SET EMAILFWD ON", r"informed|forward|e-?mail")
rec("MS SET SHOWEMAIL", mei, "MS", "SET SHOWEMAIL ON", r"on|show")
rec("MS SET SHOWEMAIL off", mei, "MS", "SET SHOWEMAIL OFF", r"off|hid")

# ---------------------------------------------------------------- transfers, Spam-Com
print("== Q TRANSFER and Q SPAM")
rec("Q TRANSFER too new", mei, "Q", f"TRANSFER {chan} wei{RUN}", r"once it has been registered for")
rec("Q TRANSFER not owner", wei, "Q", f"TRANSFER {chan} wei{RUN}", r"Only the owner")
rec("Q TRANSFER LIST", oper, "Q", "TRANSFER LIST", r"End of list")
rec("Q SPAM denied", mei, "Q", f"SPAM {chan} WARN spam", r"denied")
rec("Q SPAM WARN", oper, "Q", f"SPAM {chan} WARN advertising in #Singapore", r"WARN done")
rec("Q SPAM NOOP", oper, "Q", f"SPAM {chan} NOOP advertising again", r"NOOP done")
mei.drain(1)
rec("Q SET NOOP locked", mei, "Q", f"SET {chan} NOOP OFF", r"only Spam-Com can lift it")
rec("Q SPAM", oper, "Q", f"SPAM {chan}", r"WARN.*NOOP")
rec("Q SPAM LIST", oper, "Q", "SPAM LIST", re.escape(chan))
rec("Q SPAM LIFT", oper, "Q", f"SPAM {chan} LIFT cleaned up", r"lifted")
mei.drain(1)

print("== OS TRAINING and OS SERVER TRIAL")
rec("OS TRAINING ADD", oper, "OS", f"TRAINING ADD wei{RUN} {oper.nick}", r"in training with")
rec("OS TRAINING NOTE", oper, "OS", f"TRAINING NOTE wei{RUN} answered three NS questions well", r"Noted")
rec("OS TRAINING RESULT PROBATION", oper, "OS", f"TRAINING RESULT wei{RUN} PROBATION more practice with Q", r"probation until")
rec("OS TRAINING LIST", oper, "OS", "TRAINING LIST", rf"wei{RUN}.*probation")
rec("OS TRAINING RESULT", oper, "OS", f"TRAINING RESULT wei{RUN} PASS ready", r"oper.sh add")
rec("OS TRAINING INFO", oper, "OS", f"TRAINING INFO wei{RUN}", r"passed")
rec("OS TRAINING DEL", oper, "OS", f"TRAINING DEL wei{RUN}", r"deleted")
rec("OS SERVER TRIAL", oper, "OS", "SERVER TRIAL +14d sg9.example.net school server", r"on trial until")
rec("OS SERVER CHECK trial", oper, "OS", "SERVER CHECK sg9.example.net", r"on trial until")
rec("OS SERVER TRIAL FAIL", oper, "OS", "SERVER TRIAL FAIL sg9.example.net open proxy found", r"deny list")
oper.msg("OS", "SERVER DEL sg9.example.net")
oper.drain(1)

# ---------------------------------------------------------------- the end
print("== Q FORGET and NS UNREGISTER")
rec("Q FORGET denied", wei, "Q", f"FORGET {chan}", r"denied")
rec("Q FORGET", mei, "Q", f"FORGET {chan}", r"dropped")
rec("NS UNREGISTER", ling, "NS", "UNREGISTER", r"unregister|dropped|removed|confirm")

# ---------------------------------------------------------------- record
if RECORD:
    names = {
        f"mei{RUN}": "Mei", f"wei{RUN}": "Wei", f"ling{RUN}": "Ling", f"own{RUN}": "Owner",
        f"spam{RUN}": "AdBot", os.environ["TEST_STAFF_NAME"]: "Staff",
        chan: "#Singapore", chan2: "#Makan", chan3: "#Kopi",
    }
    for i, s in enumerate(sups, 1):
        names[s.nick] = ["Ahmad", "Bee", "Chong", "Devi", "Eng", "Farah"][i - 1]
    names[vnick] = "Farah"
    # longest first, so mei123 is not caught inside a longer nick
    order = sorted(names, key=len, reverse=True)

    def clean(t):
        for k in order:
            t = re.sub(re.escape(k), names[k], t, flags=re.I)
        t = re.sub(r"[\x02\x1f\x16\x0f]|\x03\d{0,2}(,\d{1,2})?", "", t)  # IRC formatting
        # the test container's own host names look like a user's ISP
        t = re.sub(r"[\w-]*test-run-\w+\.galaxynet_galaxynet", "bb121-6-28-77.singnet.com.sg", t)
        t = re.sub(r"\.galaxynet_galaxynet\b", ".singnet.com.sg", t)
        t = re.sub(r"(Singapore|Makan|Kopi|Ahmad|Bee|Chong|Devi|Eng|Farah|Mei|Wei|Ling|Owner)\.?" + RUN, r"\1", t)
        return t.replace(RUN, "")

    out = []
    for s in shots:
        out.append({
            "key": s["key"], "who": clean(s["who"]), "to": clean(s["to"]),
            "send": clean(s["send"]),
            "replies": [dict(r, text=clean(r["text"]), **({"chan": clean(r["chan"])} if "chan" in r else {})) for r in s["replies"]],
        })
    with open(RECORD, "w") as f:
        json.dump({"services": SERVICES, "commands": out}, f, indent=1, ensure_ascii=False)
    print(f"recorded {len(out)} commands to {RECORD}")

finish()
