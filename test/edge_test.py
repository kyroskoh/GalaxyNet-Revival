#!/usr/bin/env python3
"""
GalaxyNet revival - edge cases the smoke test does not cover.

  * permission checks: what each Q level may and may not do
  * NOVA: bad applications (too few / duplicate / unregistered / own nick /
    CHANSUP OFF supporters), CANCEL, REJECT, APPROVE of an empty channel
  * Q: INVITE, KEY, KICK, KICKBAN, UNBAN, CLEAR*, DEOPNU, AVOICE, the
    SET options, CLEARLIST, CLEARPBANS, RESET, REMOVEME by the owner
  * NS: wrong password, double REGISTER, PASS, UNREGISTER, unidentified use
  * MS: EMAIL, SET SHOWEMAIL, channel memos
  * a second leaf (sg2), if --leaf2 is given

Usage: same options as smoke_test.py. Run it after smoke_test.py in the same
container, or pass --oper-nick-pass.
"""
from irctest import *

oper = oper_login()
leaf2 = args.leaf2 or args.leaf


def user(name, where=None, email_domain="singnet.com.sg"):
    c = Client(f"{name}{RUN}", where or args.leaf)
    c.pw = register(c, f"{name}{RUN}@{email_domain}")
    auth(c, c.pw)
    return c


def try_join(c, chan, expect, timeout=5):
    """JOIN and wait for `expect`; retries if the server's join-flood limit kicks in."""
    for _ in range(4):
        c.send(f"JOIN {chan}")
        got = c.wait(rf"{expect}| 500 {c.nick} ", timeout)
        if got and re.search(rf" 500 {c.nick} ", got):
            time.sleep(8)
            continue
        return got
    return None


def join(c, chan):
    try_join(c, chan, r" 366 ")
    c.drain(0.5)


print("== NS edge cases")
nobody = Client("nobody" + RUN, args.leaf)
NEED_LOGIN = r"logged into an account|identif"
ask(nobody, "Q", "GACCESS", NEED_LOGIN)             # must be identified
ask(nobody, "NOVA", "REGISTER #x a b c d e f", NEED_LOGIN)
ask(nobody, "NS", "REGISTER not-an-email", r"not a valid|invalid")
dan = user("dan")
r = ask(dan, "NS", f"REGISTER dan{RUN}@singnet.com.sg", r"already registered|Please wait")
check("a refused REGISTER does not hand out a password", "password is" not in r, r)
dan2 = Client("dan2x" + RUN, args.hub)
ask(dan2, "NS", f"AUTH dan{RUN} wrongpass", r"incorrect|denied|password", target=f"NS@{SERVICES}")
ask(dan, "NS", f"PASS {dan.pw} N3wPassw0rd", r"changed|password")
ask(dan2, "NS", f"AUTH dan{RUN} N3wPassw0rd", r"accepted|identified", target=f"NS@{SERVICES}")
ask(dan, "MS", f"EMAIL dan.new{RUN}@starhub.net.sg", r"changed|e-?mail|address")
ask(dan, "MS", "SET SHOWEMAIL ON", r"e-?mail.*(shown|no longer hidden|now shown|visible)|hidden")
ask(dan2, "NS", f"INFO dan{RUN}", r"starhub")
ask(dan, "NS", "UNREGISTER", r"dropped|deleted|unregistered")
ask(dan2, "NS", f"INFO dan{RUN}", r"isn't registered|not registered")

print("== NOVA: bad applications")
eve = user("eve")
sups = [user(f"es{i}x", args.hub, "nus.edu.sg") for i in range(1, 7)]
chan = "#edge" + RUN
join(eve, chan)
names = [s.nick for s in sups]
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names[:5] + [names[0]]), r"more than once")
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names[:5] + [eve.nick]), r"cannot support your own")
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names[:5] + ["ghost" + RUN]), r"not a registered")
ask(sups[5], "Q", "CHANSUP OFF", r"OFF")
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names), r"does not accept")
ask(sups[5], "Q", "CHANSUP ON", r"ON")
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names), r"submitted")
ask(eve, "NOVA", f"REGISTER #other{RUN} " + " ".join(names), r"already have an application")
ask(eve, "NOVA", "LIST", r"Access denied|Unknown command|permission")        # staff only
ask(eve, "NOVA", f"APPROVE {chan}", r"Access denied|Unknown command|permission")
ask(eve, "NOVA", "CANCEL", r"withdrawn")
ask(eve, "NOVA", "STATUS", r"no pending")
ask(eve, "NOVA", f"REGISTER {chan} " + " ".join(names), r"submitted")
ask(oper, "NOVA", f"REJECT {chan} please use a real topic", r"rejected")
check("eve told about the rejection", eve.wait(r"rejected: please use a real topic", 5) is not None)
ask(oper, "NOVA", f"APPROVE {chan}", r"No pending")

print("== NOVA: approving a channel nobody is in")
empty = "#empty" + RUN
ask(eve, "NOVA", f"REGISTER {empty} " + " ".join(names), r"submitted")
ask(oper, "NOVA", f"APPROVE {empty}", r"registered to")
join(eve, empty)
eve.send(f"NAMES {empty}")
nm = eve.wait(r" 353 ", 5) or ""
check("Q joins an empty channel once someone arrives", re.search(r"[@~&]Q\b", nm) is not None, nm)
ask(eve, "Q", f"ACCESS {empty}", r"\b500\b")

print("== Q permissions by level")
# eve owns #empty; fred=50, gina=100, hank=200, ivan=350, jill=450
# kim and lou have no access. UnrealIRCd allows a new user only 2 joins of the
# same channel per 90s, so each rejoin scenario uses a different user.
lv = {}
for n, level in [("fred", 50), ("gina", 100), ("hank", 200), ("ivan", 350), ("jill", 450)]:
    c = user(n, leaf2)
    ask(eve, "Q", f"ADD {empty} {c.nick} {level}", r"added")
    join(c, empty)
    lv[n] = c
fred, gina, hank, ivan, jill = (lv[k] for k in ["fred", "gina", "hank", "ivan", "jill"])
kim, lou = user("kim", leaf2), user("lou", leaf2)
join(kim, empty)
join(lou, empty)
DENIED = r"Access denied"

ask(fred, "Q", f"VOICEME {empty}", rf"\+v {fred.nick}")
ask(fred, "Q", f"OPME {empty}", DENIED)
ask(fred, "Q", f"CHTOPIC {empty} hello", DENIED)
ask(gina, "Q", f"OPME {empty}", rf"\+o {gina.nick}")
ask(gina, "Q", f"OP {empty} {fred.nick}", DENIED)
ask(gina, "Q", f"KICK {empty} {lou.nick}", DENIED)
ask(hank, "Q", f"KICK {empty} {lou.nick} bye", rf"KICK {empty} {lou.nick}")
join(lou, empty)
ask(hank, "Q", f"PBAN {empty} *!*@x.example.com", DENIED)
ask(hank, "Q", f"CLEARBANS {empty}", DENIED)
ask(ivan, "Q", f"AOP {empty} {fred.nick} ON", DENIED)
ask(jill, "Q", f"ADD {empty} {hank.nick} 449", r"added|modified|level")
ask(jill, "Q", f"ADD {empty} {hank.nick} 450", r"denied|higher|equal")   # not up to her own level
ask(jill, "Q", f"CYCLE {empty}", DENIED)
ask(jill, "Q", f"FORGET {empty}", DENIED)
ask(gina, "Q", f"ADD {empty} {fred.nick} 10", DENIED)

print("== Q: invite, key, kickban, unban")
ask(eve, "Q", f"SET {empty} MODES +ntk sesame", r"lock")
ask(fred, "Q", f"KEY {empty}", r"sesame")
ask(nobody, "Q", f"KEY {empty}", NEED_LOGIN)
fred.send(f"PART {empty}")
fred.drain(0.5)
ask(eve, "Q", f"SET {empty} MODES +nti", r"lock")            # new lock: +k no longer locked
ask(eve, "Q", f"CLEARMODES {empty}", r"-[a-z]*k")          # ... so CLEARMODES drops the key
check("fred cannot join +i", try_join(fred, empty, r" 473 ") is not None)
ask(fred, "Q", f"INVITE {empty}", rf"INVITE {fred.nick} :?{empty}|invited|INVITE")
check("fred joins after Q INVITE", try_join(fred, empty, rf"JOIN :?{empty}") is not None)
ask(eve, "Q", f"SET {empty} MODES +nt", r"lock")
ask(eve, "Q", f"CLEARMODES {empty}", r"-[a-z]*i")
ask(hank, "Q", f"KICKBAN {empty} {kim.nick} testing kickban", rf"KICK {empty} {kim.nick}")
check("kim is banned", try_join(kim, empty, r" 474 ") is not None)
ask(fred, "Q", f"UNBAN {empty} {kim.nick}", DENIED)          # UNBAN is level 200
ask(hank, "Q", f"UNBAN {empty} {kim.nick}", r"unbanned|-b")
check("kim can rejoin after UNBAN", try_join(kim, empty, rf"JOIN :?{empty}") is not None)

print("== Q: clearing and DEOPNU")
ask(gina, "Q", f"OPME {empty}", r"")
ask(fred, "Q", f"VOICEME {empty}", r"")
r = ask(ivan, "Q", f"CLEARVOICE {empty}", rf"-v {fred.nick}")
check("CLEARVOICE gives no per-user error spam", "do not have the access" not in r, r)
r = ask(ivan, "Q", f"CLEAROPS {empty}", rf"-o {gina.nick}")
check("CLEAROPS leaves the owner (higher level) alone", f"-o {eve.nick}" not in r, r)
ask(ivan, "Q", f"BAN {empty} *!*@c.example.com", r"\+b")
ask(ivan, "Q", f"CLEARBANS {empty}", r"-b \*!\*@c\.example\.com")
ask(ivan, "Q", f"CLEAR {empty}", r"Cleared modes")
# someone gets +o without having OPME (level 100); DEOPNU removes it
ask(eve, "Q", f"OP {empty} {fred.nick}", rf"\+o {fred.nick}")
ask(eve, "Q", f"DEOPNU {empty}", rf"-o {fred.nick}|Deopped 1")

print("== Q: HELP, SET (GalaxyNet settings), STATUS, NOOP, STRICTOPS, CHANNOTELVL")
ask(gina, "Q", "HELP SET", r"ChanInfo.*DefMode.*DefTopic.*NoOp.*StrictMode.*StrictOps.*StrictTopic")
ask(gina, "Q", "HELP SET STRICTOPS", r"deops them")
ask(gina, "Q", "HELP COMMANDS", r"OPME.*PBAN")
ask(gina, "Q", "HELP CHANNOTELVL", r"499 level")
ask(ivan, "Q", f"SET {empty} CHANINFO nope", DENIED)               # SET is 450
ask(jill, "Q", f"SET {empty} CHANINFO The best channel in SG", r"description")
ask(jill, "Q", f"SET {empty} DEFTOPIC My channel is great", r"TOPIC .*My channel is great")
ask(jill, "Q", f"SET {empty} DEFMODE +tnm", r"lock")
ask(jill, "Q", f"SET {empty} FOO bar", r"Unknown setting")
ask(ivan, "Q", f"STATUS {empty}", DENIED)                          # STATUS is 400
ask(jill, "Q", f"STATUS {empty}", r"ChanInfo +: The best channel.*DefMode +: \+tnm.*DefTopic +: My channel is great.*StrictMode +: ON")
ask(jill, "Q", f"SET {empty} STRICTMODE OFF", r"StrictMode .*OFF")
ask(jill, "Q", f"STATUS {empty}", r"StrictMode +: OFF")
ask(jill, "Q", f"SET {empty} STRICTMODE ON", r"StrictMode .*ON")
ask(jill, "Q", f"SET {empty} DEFMODE +tn", r"lock")
# STRICTOPS: an op who ops someone without access sees them deopped at once
ask(jill, "Q", f"SET {empty} STRICTOPS ON", r"now \W?on")
ask(gina, "Q", f"OPME {empty}", rf"\+o {gina.nick}")
gina.send(f"MODE {empty} +o {lou.nick}")
check("STRICTOPS: Q deops a user without access", gina.wait(rf":Q!\S+ MODE {empty} -o {lou.nick}", 5) is not None)
ask(jill, "Q", f"SET {empty} STRICTOPS OFF", r"now \W?off")
# NOOP: nobody keeps ops
ask(jill, "Q", f"SET {empty} NOOP ON", rf"MODE {empty} -o+ .*{gina.nick}")   # existing ops removed
ask(gina, "Q", f"OPME {empty}", r"NOOP")
ask(eve, "Q", f"OP {empty} {gina.nick}", r"NOOP")
ask(eve, "Q", f"AOP {empty} {gina.nick} ON", r"is now .*ON")
gina.send(f"PART {empty}")
gina.drain(0.5)
try_join(gina, empty, r" 366 ")
check("NOOP: no auto-op on join", gina.wait(rf"MODE {empty} \+o {gina.nick}", 3) is None)
ask(eve, "Q", f"AOP {empty} {gina.nick} OFF", r"is now .*OFF")
ask(jill, "Q", f"STATUS {empty}", r"NoOp +: ON")
ask(jill, "Q", f"SET {empty} NOOP OFF", r"NoOp .*OFF")
ask(gina, "Q", f"OPME {empty}", rf"\+o {gina.nick}")
# CHANNOTELVL: 499 command, never under 100
ask(jill, "Q", f"CHANNOTELVL {empty} 200", DENIED)
ask(eve, "Q", f"CHANNOTELVL {empty} 99", r"between 100")
ask(eve, "Q", f"CHANNOTELVL {empty} 200", r"level .*200")
ask(gina, "MS", f"NOTE {empty} level 100 is below 200", r"need level 200")
ask(hank, "MS", f"NOTE {empty} level 200 may send", r"sent")
ask(eve, "Q", f"CHANNOTELVL {empty} 100", r"level .*100")

print("== Q: AVOICE, SET options, PBAN lists")
ask(eve, "Q", f"AVOICE {empty} {fred.nick} ON", r"is now .*ON")
ask(eve, "Q", f"AVOICE {empty} {kim.nick} ON", r"not on the user list")   # needs access first
ask(eve, "Q", f"ADD {empty} {kim.nick} 10", r"added")
ask(eve, "Q", f"AVOICE {empty} {kim.nick} ON", r"is now .*ON")
kim.send(f"PART {empty}")
kim.drain(0.5)
time.sleep(1)
check("kim auto-voiced on rejoin", try_join(kim, empty, rf"MODE {empty} \+v {kim.nick}") is not None)
ask(eve, "Q", f"AVOICE {empty} {kim.nick} OFF", r"is now .*OFF")
ask(eve, "Q", f"SET {empty} STRICTOPS ON", r"secure ?ops|now on|enabled")
ask(eve, "Q", f"SET {empty} STRICTTOPIC ON", r"lock")
ask(gina, "Q", f"CHTOPIC {empty} locked?", r"")
ask(eve, "Q", f"SET {empty} STRICTTOPIC OFF", r"now \W?off")
ask(eve, "Q", f"SET {empty} TOPIC Q set this topic", r"TOPIC .*Q set this topic")
ask(eve, "Q", f"SET {empty} STRICTMODE ON", r"keep ?modes|now \W?on|enabled")
ask(eve, "Q", f"SET {empty} CHANNOTELVL 100", r"MEMO|level")
ask(gina, "MS", f"NOTE {empty} channel memo test", r"sent")
ask(fred, "MS", f"NOTE {empty} level 50 is too low", r"need level 100")
ask(eve, "Q", f"SET {empty} NOCHANNOTES ON", r"MEMO|disabled")
ask(gina, "MS", f"NOTE {empty} should fail", r"notes are disabled")
ask(eve, "Q", f"SET {empty} NOCHANNOTES OFF", r"MEMO|level")
ask(eve, "Q", f"PBAN {empty} *!*@a.example.com", r"added")
ask(eve, "Q", f"PBAN {empty} *!*@b.example.com", r"added")
ask(eve, "Q", f"CLEARPBANS {empty}", r"clear|deleted|empty")
ask(eve, "Q", f"PBANS {empty}", r"empty|no ")
ask(eve, "Q", f"RESET {empty}", r"reset")
ask(eve, "Q", f"REMOVEME {empty}", r"owner")
ask(eve, "Q", f"CLEARLIST {empty}", r"clear|deleted|empty")
ask(eve, "Q", f"LIST {empty}", r"empty|no ")
ask(gina, "Q", f"OPME {empty}", DENIED)          # gina lost her access with CLEARLIST

print("== Cross-leaf chat")
fred.send(f"PRIVMSG {eve.nick} :hello from {leaf2}")
check(f"message from {leaf2} reaches {args.leaf}", eve.wait(rf"PRIVMSG {eve.nick} :hello from", 5) is not None)

ask(eve, "Q", f"FORGET {empty}", r"dropped")

finish()
