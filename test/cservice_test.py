#!/usr/bin/env python3
"""
GalaxyNet revival - Cservice by services: NS LOSTPASS, EMAIL, CHANGENICK,
BOTFLAG and NOVA's wait after a rejection (phase 8a); Q TRANSFER and Spam-Com's
Q SPAM (phase 8b); OS TRAINING (phase 8c).

Run by test/cservice_test.sh, which turns mail to files (MAIL_MODE=file) and
gives this test the services' outbox at /outbox, so it reads the codes and
passwords from the mails as a user would.
"""
import glob
from irctest import *

OUTBOX = "/outbox"
DOMAIN = os.environ.get("NETWORK_DOMAIN") or "galaxynet.cc"
wait_for_services()


def mail_to(address, pattern, since, secs=8):
    """the first group of pattern in the newest mail to address sent after since"""
    rx = re.compile(pattern)
    end = time.time() + secs
    while time.time() < end:
        for f in sorted(glob.glob(f"{OUTBOX}/*.eml"), key=os.path.getmtime, reverse=True):
            if os.path.getmtime(f) < since - 1:
                continue
            text = open(f, errors="replace").read()
            head = text.split("\n\n", 1)[0]
            if re.search(rf"^To:.*{re.escape(address)}", head, re.M | re.I):
                m = rx.search(text)
                if m:
                    return m.group(1)
        time.sleep(0.5)
    return None


def reg(c, address):
    """NS REGISTER; the password comes by mail"""
    t = time.time()
    ask(c, "NS", f"REGISTER {address}", r"has been sent|registered")
    return mail_to(address, rf"AUTH {re.escape(c.nick)} (\S+)", t)


def staff_login():
    name = os.environ["TEST_STAFF_NAME"]
    c = Client(name, args.hub_tls or hp(args.hub)[0] + ":6697", tls=True)
    c.msg("NS", f"REGISTER {name}.{RUN}@{DOMAIN}")
    c.drain(1.5)
    c.send(f"OPER {name} {os.environ['TEST_STAFF_PASS']}")
    check(f"staff: /oper {name}", c.wait(r" 381 ", 5) is not None)
    c.send(f"USERIP {c.nick}")
    ip = (c.wait(r" 340 ", 5) or "").rsplit("@", 1)[-1].strip()
    ask(c, "OS", f"EXCEPTION ADD +1h {ip} 60 cservice test", r"added|already|set to|updated")
    return c


def oper_login(env):
    """a Spam-Com oper (scripts/oper.sh add <name> spamcom)"""
    name = os.environ[env + "_NAME"]
    c = Client(name, args.hub_tls or hp(args.hub)[0] + ":6697", tls=True)    # /oper needs TLS
    c.msg("NS", f"REGISTER {name}.{RUN}@{DOMAIN}")
    c.drain(1.5)
    c.send(f"OPER {name} {os.environ[env + '_PASS']}")
    check(f"spamcom: /oper {name}", c.wait(r" 381 ", 5) is not None)
    c.drain(1)
    return c


staff = staff_login()

# ------------------------------------------------------------------ LOSTPASS
print("== NS LOSTPASS: a new password through the registered address")
lu = Client("lp" + RUN, args.leaf)
lmail = f"lp{RUN}@singnet.com.sg"
lpw = reg(lu, lmail)
check("the password came by mail", lpw is not None)
x = Client("lx" + RUN, args.leaf)                       # anyone may ask
ask(x, "NS", f"LOSTPASS nobody{RUN}", r"isn't registered")
t = time.time()
ask(x, "NS", f"LOSTPASS lp{RUN}", r"code has been sent")
code = mail_to(lmail, rf"LOSTPASS lp{RUN} (\S+)", t)
check("the code came by mail, to the registered address", code is not None)
ask(x, "NS", f"LOSTPASS lp{RUN}", r"short while ago")          # no flood of mails
ask(x, "NS", f"LOSTPASS lp{RUN} WRONGCODE", r"wrong or too old")
r = ask(x, "NS", f"LOSTPASS lp{RUN} {code}", r"new password is")
m = re.search(r"new password is \x02?(\S+?)\x02? ", r)
newpw = m.group(1) if m else ""
ask(x, "NS", f"LOSTPASS lp{RUN} {code}", r"wrong or too old")  # a code works once
lu.send("QUIT"); time.sleep(1)
lu = Client("lp" + RUN, args.leaf)
ask(lu, "NS", f"AUTH lp{RUN} {lpw}", r"incorrect", target=f"NS@{SERVICES}")
ask(lu, "NS", f"AUTH lp{RUN} {newpw}", r"password accepted", target=f"NS@{SERVICES}")

# ------------------------------------------------------------------ EMAIL
print("== NS EMAIL: a confirmed change of address, no free mail")
ask(lu, "NS", "EMAIL lp@gmail.com", r"free e-mail provider")
ask(lu, "MS", "EMAIL lp@hotmail.com", r"free e-mail provider")    # MS EMAIL follows the same rules
ask(lu, "NS", f"EMAIL {lmail}", r"already your address")
nmail = f"lp{RUN}@starhub.net.sg"
t = time.time()
ask(lu, "NS", f"EMAIL {nmail}", r"code has been sent")
code = mail_to(nmail, r"EMAIL CONFIRM (\S+)", t)
check("the code came to the new address", code is not None)
ask(lu, "NS", "EMAIL CONFIRM WRONGCODE", r"wrong or too old")
t = time.time()
ask(lu, "NS", f"EMAIL CONFIRM {code}", r"address is now")
check("the old address is told", mail_to(lmail, rf"is now ({re.escape(nmail)})", t) is not None)
t = time.time()
ask(x, "NS", f"LOSTPASS lp{RUN}", r"code has been sent")      # LOSTPASS now uses the new address
check("LOSTPASS mails the new address", mail_to(nmail, rf"LOSTPASS lp{RUN} (\S+)", t) is not None)
print("== the old shortcuts around these rules are gone")
ask(lu, "MS", f"SETMAIL x{RUN}@gmail.com", r"Unknown command|isn't|not a valid|no such")
ask(lu, "NS", "SET PASSWORD Kopi12345", r"Unknown command|isn't|no such|Syntax")

# ------------------------------------------------------------------ CHANGENICK
print("== NS CHANGENICK: keep every channel access under a new nick")
cu = Client("cn" + RUN, args.leaf)
cpw = reg(cu, f"cn{RUN}@singnet.com.sg")
sups = []
for i in range(1, 7):
    s = Client(f"s{i}c{RUN}", args.hub)
    s.msg("NS", f"REGISTER s{i}c{RUN}@nus.edu.sg")
    s.drain(1)
    sups.append(s)
chan = "#cn" + RUN
cu.send(f"JOIN {chan}"); cu.wait(r" 366 ")
ask(cu, "NOVA", f"REGISTER {chan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(staff, "NOVA", f"APPROVE {chan}", r"registered to")
cu.drain(1)
ask(cu, "Q", f"AOP {chan} cn{RUN} ON", r"Auto-op")
ask(cu, "NS", "CHANGENICK", r"Change your nick first")
cu.send(f"NICK cm{RUN}")
cu.wait(rf"NICK :?cm{RUN}", 5)
cu.nick = "cm" + RUN
cu.drain(1)
ask(cu, "NS", "CHANGENICK", rf"now \x02?cm{RUN}\x02?, with all your channel access")
ask(cu, "Q", f"ACCESS {chan}", r"\b500\b")
ask(cu, "Q", f"STATUS {chan}", rf"Owner +: cm{RUN}")
ask(cu, "NS", f"INFO cn{RUN}", r"isn't registered")                # the old nick is free
x.send(f"JOIN {chan}"); x.wait(r" 366 ")     # someone stays, so Q stays and the channel too
cu.send(f"PART {chan}"); cu.drain(1)
cu.send(f"JOIN {chan}")
check("AOP still works under the new nick", cu.wait(rf"MODE {chan} \+o cm{RUN}", 5) is not None)
cu.send("QUIT"); time.sleep(1)
cu = Client("cm" + RUN, args.leaf)
ask(cu, "NS", f"AUTH cm{RUN} {cpw}", r"password accepted", target=f"NS@{SERVICES}")

# ------------------------------------------------------------------ BOTFLAG
print("== NS BOTFLAG: one flagged bot per person, approved by Cservice")
bmail = f"bo{RUN}@singnet.com.sg"
bo = Client("bo" + RUN, args.leaf)
reg(bo, bmail)
bot = Client("bt" + RUN, args.leaf)
botpw = reg(bot, bmail)                                  # the bot: same owner, same address
other = Client("bz" + RUN, args.leaf)
reg(other, f"bz{RUN}@pacific.net.sg")
ask(bo, "NS", f"BOTFLAG APPLY nobody{RUN} quiz", r"not registered")
ask(bo, "NS", f"BOTFLAG APPLY bo{RUN} quiz", r"its own registered nick")
ask(bo, "NS", f"BOTFLAG APPLY bz{RUN} quiz", r"your own address")
ask(bo, "NS", f"BOTFLAG APPLY bt{RUN} Runs the Friday quiz in #Singapore", r"sent to Cservice")
ask(bo, "NS", "BOTFLAG STATUS", r"pending review")
ask(bo, "NS", "BOTFLAG LIST", r"Syntax|Unknown|denied|access")
ask(staff, "NS", "BOTFLAG LIST", rf"bt{RUN}.*bo{RUN}.*Friday quiz")
ask(staff, "NS", f"BOTFLAG APPROVE bt{RUN} looks fine", rf"flagged bot of \x02?bo{RUN}")
check("the owner is told", bo.wait(r"has its bot flag", 5) is not None)
ask(x, "NS", f"INFO bt{RUN}", rf"\[BOT\] of bo{RUN}")
bot.send("QUIT"); time.sleep(1)
bot = Client("bt" + RUN, args.leaf)
ask(bot, "NS", f"AUTH bt{RUN} {botpw}", r"password accepted", target=f"NS@{SERVICES}")
bot.send(f"WHOIS bt{RUN}")
check("a flagged bot gets the bot mode when it logs in", bot.wait(rf" 335 \S+ bt{RUN} ", 5) is not None)
bot2 = Client("bu" + RUN, args.leaf)
reg(bot2, bmail)
ask(bo, "NS", f"BOTFLAG APPLY bu{RUN} a second bot", r"one bot per person")
ask(staff, "NS", f"BOTFLAG DEL bt{RUN} quiz is over", r"removed")
ask(x, "NS", f"INFO bt{RUN}", r"registered")
check("the [BOT] marker is gone", "[BOT]" not in ask(x, "NS", f"INFO bt{RUN}", r"."))

# ------------------------------------------------------------------ NOVA rejected
print("== NOVA: a rejected channel waits 14 days")
ru = Client("rj" + RUN, args.leaf)
reg(ru, f"rj{RUN}@singnet.com.sg")
rchan = "#rj" + RUN
ru.send(f"JOIN {rchan}"); ru.wait(r" 366 ")
ask(ru, "NOVA", f"REGISTER {rchan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(staff, "NOVA", f"REJECT {rchan} Supporters must use the channel", r"rejected")
check("the applicant is told when to apply again", ru.wait(r"apply again from", 5) is not None)
ask(ru, "NOVA", "STATUS", r"was rejected: Supporters must use the channel.*apply for it again from")
ask(ru, "NOVA", f"REGISTER {rchan} " + " ".join(s.nick for s in sups), r"was rejected on .*applied for again from")
ask(cu, "NOVA", f"REGISTER {rchan} " + " ".join(s.nick for s in sups), r"was rejected on")    # anyone, not just the applicant

# ------------------------------------------------------------------ TRANSFER
AGE = int(os.environ.get("TEST_TRANSFER_AGE", "20"))
print(f"== Q TRANSFER: a channel {AGE}s old (60 days on the network), to someone at 499")
to = Client("to" + RUN, args.leaf)                       # the owner
reg(to, f"to{RUN}@singnet.com.sg")
tn = Client("tn" + RUN, args.leaf)                       # the new owner
reg(tn, f"tn{RUN}@starhub.net.sg")
tchan = "#tr" + RUN
to.send(f"JOIN {tchan}"); to.wait(r" 366 ")
ask(to, "NOVA", f"REGISTER {tchan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(staff, "NOVA", f"APPROVE {tchan}", r"registered to")
t_reg = time.time()
to.drain(1)
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"once it has been registered for")
ask(tn, "Q", f"TRANSFER {tchan} to{RUN}", r"Only the owner")

# ------------------------------------------------------------------ SPAM
print("== Q SPAM: Spam-Com warns, stops ops, suspends and lifts")
sp = oper_login("TEST_SPAM")
schan = "#sp" + RUN
so = Client("so" + RUN, args.leaf)
reg(so, f"so{RUN}@singnet.com.sg")
so.send(f"JOIN {schan}"); so.wait(r" 366 ")
ask(so, "NOVA", f"REGISTER {schan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(staff, "NOVA", f"APPROVE {schan}", r"registered to")
so.send(f"PART {schan}"); so.drain(1)
so.send(f"JOIN {schan}"); so.wait(r" 366 "); so.drain(2)
ask(so, "Q", f"SPAM {schan} WARN flooding", r"Access denied|Unknown command|denied")   # not for users
ask(sp, "Q", f"SPAM {schan}", r"has not acted on")
ask(sp, "Q", f"SPAM {schan} WARN", r"Give a reason")
ask(sp, "Q", f"SPAM {schan} WARN mass advertising in #Singapore", r"WARN done")
check("the owner is told at once", so.wait(r"Spam-Com warns", 5) is not None)
ask(so, "MS", "LIST", r"Spam-Com|Q")                                # and by memo
ask(sp, "Q", f"SPAM {schan} NOOP advertising again", rf"MODE {schan} -o .*so{RUN}|NOOP done")
ask(so, "Q", f"SET {schan} NOOP OFF", r"only Spam-Com can lift it.*#")
ask(so, "Q", f"OP {schan}", r"NoOp|denied|not|cannot|can't")
ask(sp, "Q", f"SPAM {schan} SUSPEND still advertising", r"suspended")
ask(sp, "Q", "SPAM LIST", rf"{schan}.*suspended")
ask(sp, "Q", f"SPAM {schan}", r"WARN.*NOOP.*SUSPEND")
ask(staff, "Q", f"SPAM {schan}", r"WARN")                           # network admins are on Spam-Com too
ask(sp, "Q", f"SPAM {schan} LIFT owner has cleaned up", r"lifted")
ask(so, "Q", f"SET {schan} NOOP ON", r"NoOp .*ON")                   # the owner has it back
ask(so, "Q", f"SET {schan} NOOP OFF", r"NoOp .*OFF")
ask(sp, "Q", f"SPAM {schan} LIFT", r"nothing to lift")

print("== Q TRANSFER, continued")
left = AGE + 1 - (time.time() - t_reg)
if left > 0:
    time.sleep(left)
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", rf"Add \x02?tn{RUN}\x02? at level 499 first")
ask(to, "Q", f"ADD {tchan} tn{RUN} 499", r"added|level")
ask(to, "Q", f"TRANSFER {tchan} to{RUN}", r"already own")
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"asked to accept")
check("the new owner is asked", tn.wait(rf"TRANSFER {tchan} ACCEPT", 5) is not None)
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"already pending")
ask(staff, "Q", f"TRANSFER {tchan} APPROVE", r"No accepted transfer")    # not before the new owner says yes
ask(sups[0], "Q", f"TRANSFER {tchan} STATUS", r"Access denied")
ask(to, "Q", f"TRANSFER {tchan} ACCEPT", rf"Only tn{RUN}")
ask(tn, "Q", f"TRANSFER {tchan} CANCEL", r"cancelled")
check("the owner is told", to.wait(r"was cancelled by", 5) is not None)
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"asked to accept")
ask(tn, "Q", f"TRANSFER {tchan} ACCEPT", r"Cservice will review")
check("the owner is told", to.wait(r"accepted .*Cservice will review", 5) is not None)
ask(to, "Q", f"TRANSFER {tchan} STATUS", r"accepted, waiting for Cservice")
ask(tn, "Q", "TRANSFER LIST", r"Access denied")
ask(staff, "Q", "TRANSFER LIST", rf"{tchan}.*to{RUN}.*tn{RUN}.*accepted")
ask(staff, "Q", f"TRANSFER {tchan} REJECT", r"Give a reason")
ask(staff, "Q", f"TRANSFER {tchan} REJECT the owner must ask in person", r"rejected")
check("both are told why", tn.wait(r"not approved: the owner must ask", 5) is not None and
      to.wait(r"not approved", 5) is not None)
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"asked to accept")
ask(tn, "Q", f"TRANSFER {tchan} ACCEPT", r"Cservice will review")
ask(staff, "Q", f"TRANSFER {tchan} APPROVE", rf"now belongs to \x02?tn{RUN}")
check("the new owner is told", tn.wait(r"You are the owner of", 5) is not None)
ask(tn, "Q", f"STATUS {tchan}", rf"Owner +: tn{RUN}")
ask(tn, "Q", f"ACCESS {tchan}", r"\b500\b")
ask(tn, "Q", f"ACCESS {tchan} to{RUN}", r"\b499\b")                     # the old owner keeps 499
check("the new owner has no 499 entry left",
      f"tn{RUN}" not in ask(tn, "Q", f"XACCESS {tchan} LIST", rf"to{RUN}"))
ask(to, "Q", f"TRANSFER {tchan} tn{RUN}", r"Only the owner")

# ------------------------------------------------------------------ TRAINING
print("== OS TRAINING: helper trainees, mentors and results (opers only)")
tr = Client("tr" + RUN, args.leaf)
reg(tr, f"tr{RUN}@singnet.com.sg")
ask(tr, "OS", "TRAINING LIST", r"denied|not an oper|Access")                # trainees can't see it
ask(sp, "OS", "TRAINING LIST", r"End of list")                              # any oper can
ask(sp, "OS", f"TRAINING ADD tr{RUN} {sp.nick}", r"Access denied")           # only staff add
ask(staff, "OS", f"TRAINING ADD tr{RUN} nobody{RUN}", r"isn't registered")
ask(staff, "OS", f"TRAINING ADD tr{RUN} so{RUN}", r"must be an oper")
ask(staff, "OS", f"TRAINING ADD tr{RUN} {sp.nick} +14d", rf"in training with \x02?{sp.nick}")
check("the mentor is told", sp.wait(rf"You mentor tr{RUN}", 5) is not None)
check("the trainee is told who the mentor is", tr.wait(rf"Your mentor is {sp.nick}", 5) is not None)
ask(staff, "OS", f"TRAINING ADD tr{RUN} {sp.nick}", r"already in training")
ask(sp, "OS", f"TRAINING NOTE tr{RUN} patient with newcomers in #Cservice", r"Noted")
ask(staff, "OS", f"TRAINING INFO tr{RUN}", rf"mentor \x02?{sp.nick}.*training, until.*patient with newcomers")
ask(sp, "OS", f"TRAINING RESULT tr{RUN} PASS", r"Access denied")           # results are for staff
ask(staff, "OS", f"TRAINING RESULT tr{RUN} MAYBE", r"Syntax")
ask(staff, "OS", f"TRAINING RESULT tr{RUN} PROBATION more practice with bans", r"on probation until")
ask(sp, "OS", "TRAINING LIST", rf"tr{RUN}.*mentor {sp.nick}.*probation")
ask(staff, "OS", f"TRAINING RESULT tr{RUN} PASS ready", r"PASS.*oper.sh add tr" + RUN + " helper")
check("the mentor is told the result", sp.wait(rf"Training result for tr{RUN}: PASS", 5) is not None)
check("the trainee is not told the result", "Training result" not in " ".join(tr.drain(2)))
ask(staff, "OS", f"TRAINING RESULT tr{RUN} FAIL", r"already has a result: passed")
check("LIST leaves out finished training", f"tr{RUN}" not in ask(sp, "OS", "TRAINING LIST", r"End of list"))
ask(sp, "OS", "TRAINING LIST ALL", rf"tr{RUN}.*passed")
ask(sp, "OS", f"TRAINING INFO tr{RUN}", r"PROBATION: more practice.*PASS: ready")
ask(sp, "OS", f"TRAINING DEL tr{RUN}", r"Access denied")
ask(staff, "OS", f"TRAINING DEL tr{RUN}", r"deleted")
ask(staff, "OS", f"TRAINING INFO tr{RUN}", r"not a trainee")

print("== NOVA FORCEREGISTER: network admins register channels to a nick, no supporters")
fo = Client("fo" + RUN, args.leaf)                       # the nick the channels go to
reg(fo, f"fo{RUN}@singnet.com.sg")
fa = Client("fa" + RUN, args.leaf)                       # someone who applied for one of them
reg(fa, f"fa{RUN}@singnet.com.sg")
fchan, fchan2, fchan3 = "#fa" + RUN, "#fb" + RUN, "#fc" + RUN
fa.send(f"JOIN {fchan}"); fa.wait(r" 366 ")
ask(fa, "NOVA", f"REGISTER {fchan} " + " ".join(s.nick for s in sups), r"has been submitted")
ask(fo, "NOVA", f"FORCEREGISTER {fchan3} fo{RUN}", r"Access denied")         # not for users
ask(sp, "NOVA", f"FORCEREGISTER {fchan3} fo{RUN}", r"Access denied")         # nor for other opers
ask(staff, "NOVA", f"FORCEREGISTER {fchan3} nobody{RUN}", r"isn't registered")
ask(staff, "NOVA", f"FORCEREGISTER fo{RUN}", r"Syntax")
ask(staff, "NOVA", f"FORCEREGISTER {fchan3} fo{RUN}", rf"{re.escape(fchan3)}\x02 registered to \x02fo{RUN}")
check("the owner is told", fo.wait(rf"registered {re.escape(fchan3)} to you", 5) is not None)
out = ask(staff, "NOVA", f"FORCEREGISTER {fchan},{fchan2} {chan} {rchan} nochan fo{RUN}", r"of 5 channel\(s\) registered")
check("pending application: registered anyway", f"{fchan}\x02 registered to" in out, out[-500:])
check("rejected 14-day wait: registered anyway", f"{rchan}\x02 registered to" in out, out[-500:])
check("comma list", f"{fchan2}\x02 registered to" in out, out[-500:])
check("a registered channel is left alone", f"{chan}\x02 is already registered" in out, out[-500:])
check("an invalid name is refused, the rest done", "nochan" in out and "3 of 5" in out, out[-500:])
check("the applicant is told", fa.wait(rf"application for {re.escape(fchan)} was closed", 5) is not None)
ask(fa, "NOVA", "STATUS", r"no pending application")
ask(fo, "Q", f"CHANINFO {fchan}", rf"fo{RUN}")

finish()
