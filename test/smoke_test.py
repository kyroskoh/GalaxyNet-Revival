#!/usr/bin/env python3
"""
GalaxyNet revival - end-to-end smoke test.

Connects several IRC clients to both leaves (the hub takes no clients) and walks
through the classic GalaxyNet commands: NS REGISTER/AUTH, NOVA channel
registration with 6 supporters, Q levels, OPME, AOP, bans, MS memos ...

Usage:
  python3 smoke_test.py --leaf HOST:PORT --hub OTHER_LEAF:PORT [--hub-host HUB] --oper-pass PASSWORD [--oper-nick NICK]
Exit code 0 = all checks passed.
"""
from irctest import *

print("== The hub takes no clients")
hub_refuses_clients()

oper = oper_login()

print("== NS: nickname registration (GalaxyNet style, generated password)")
alice = Client("alice" + RUN, args.leaf)
ask(alice, "NS", "VERSION", r"Pulsar")
ask(alice, "NS", "REGISTER alice@gmail.com", r"free e-mail provider")
apw = register(alice, f"alice{RUN}@singnet.com.sg")
auth(alice, apw)
ask(alice, "NS", "WHOAMI", r"alice" + RUN)
ask(alice, "NS", f"WHOIS alice{RUN}", r"registered")

print("== NS from the second leaf (cross-server)")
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

print("== Q: OPME / OP / DEOPME with bob (level 100, on the second leaf)")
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
ask(alice, "Q", f"STATUS {chan}", rf"Owner +: {alice.nick}.*DefMode +: \+nt")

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

finish()
