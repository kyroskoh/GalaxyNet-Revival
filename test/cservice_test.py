#!/usr/bin/env python3
"""
GalaxyNet revival - Cservice by services (phase 8a): NS LOSTPASS, EMAIL,
CHANGENICK, BOTFLAG and NOVA's wait after a rejection.

Run by test/cservice_test.sh, which turns mail to files (MAIL_MODE=file) and
gives this test the services' outbox at /outbox, so it reads the codes and
passwords from the mails as a user would.
"""
import glob
from irctest import *

OUTBOX = "/outbox"
DOMAIN = os.environ.get("NETWORK_DOMAIN") or "galaxynet.org"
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

finish()
