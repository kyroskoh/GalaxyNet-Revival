#!/usr/bin/env python3
"""
perm_test.py - nick expiry and NS PERM (nicks that never expire).
Run by perm_test.sh, which sets NICK_EXPIRE / EXPIRE_CHECK_INTERVAL short and
adds the test opers tnet (netadmin) and thub (hubadmin) with known passwords.
Needs: TEST_NETADMIN_PASS, TEST_HUBADMIN_PASS, NICK_EXPIRE_SECONDS in the environment.
"""
from irctest import *

wait_for_services()

E = os.environ
TLS = hp(args.hub)[0] + ":6697"
EXPIRE = int(E.get("NICK_EXPIRE_SECONDS") or 120)


def oper_with_services(nick, pw_oper):
    """registers <nick>, AUTHs and /opers as <nick> (named oper from secrets/opers.conf)"""
    c = Client(nick, TLS, tls=True)
    pw = register(c, f"{nick}.{RUN}@galaxynet.org")
    auth(c, pw)
    c.send(f"OPER {nick} {pw_oper}")
    check(f"{nick}: /oper {nick}", c.wait(r" 381 ", 5) is not None)
    return c


root = oper_login()

print("== a normal user: expiry and applying")
alice = Client("alice" + RUN, args.leaf)
apw = register(alice, f"alice{RUN}@galaxynet.org")
auth(alice, apw)
ask(alice, "NS", "PERM STATUS", r"expires on")
ask(alice, "NS", "PERM APPLY", r"why")
ask(alice, "NS", "PERM APPLY I run the #Singapore channel since 2003", r"sent to the network admins")
ask(alice, "NS", "PERM APPLY again", r"already have an application pending")
ask(alice, "NS", "PERM STATUS", r"pending review")
ask(alice, "NS", "PERM LIST", r"Access denied|permission")
ask(alice, "NS", f"PERM ADD {alice.nick}", r"Access denied|permission")
ask(alice, "NS", "PERM CANCEL", r"withdrawn")
ask(alice, "NS", "PERM CANCEL", r"no pending application")
ask(alice, "NS", "PERM APPLY I run the #Singapore channel since 2003", r"sent to the network admins")

print("== who may decide: network admins only")
hub = oper_with_services("thub", E["TEST_HUBADMIN_PASS"])
ask(hub, "NS", "PERM LIST", r"Access denied|permission")
ask(hub, "NS", f"PERM APPROVE {alice.nick}", r"Access denied|permission")
net = oper_with_services("tnet", E["TEST_NETADMIN_PASS"])
ask(net, "NS", "PERM LIST", rf"{alice.nick}.*#Singapore")

print("== reject, apply again, approve")
ask(net, "NS", f"PERM REJECT {alice.nick} tell us more about the channel", r"rejected")
r = " | ".join(alice.drain(2))
check("alice is told why (memo / notice)", "not accepted" in r and "tell us more" in r, r[-300:])
ask(alice, "NS", "PERM STATUS", r"expires on")
ask(alice, "NS", "PERM APPLY founder of #Singapore, 300 regulars", r"sent")
ask(net, "NS", f"PERM APPROVE {alice.nick} long-time channel owner", r"never expires")
r = " | ".join(alice.drain(2))
check("alice is told it was approved", "approved" in r, r[-300:])
ask(alice, "NS", "PERM STATUS", r"never expires")
ask(net, "NS", "PERM LIST", rf"{alice.nick}.*by tnet.*long-time channel owner")
ask(net, "NS", f"PERM APPROVE {alice.nick}", r"No pending application")

print("== ADD / DEL any nick")
bob = Client("bob" + RUN, args.leaf)
bpw = register(bob, f"bob{RUN}@galaxynet.org")
auth(bob, bpw)
ask(net, "NS", f"PERM ADD {bob.nick} network staff", r"now never expires")
ask(net, "NS", f"PERM ADD {bob.nick}", r"already never expires")
ask(net, "NS", f"PERM DEL {bob.nick} left the staff", r"expires normally again")
ask(net, "NS", f"PERM DEL {bob.nick}", r"already expires normally")
ask(net, "NS", "PERM ADD nosuchnick" + RUN, r"isn.t registered|not registered")
ask(root, "NS", f"PERM ADD {bob.nick} Services Root can too", r"now never expires")

print(f"== expiry: nicks nobody AUTHs for {EXPIRE}s are removed, permanent ones stay")
carol = Client("carol" + RUN, args.leaf)
cpw = register(carol, f"carol{RUN}@galaxynet.org")
auth(carol, cpw)
dave = Client("dave" + RUN, args.leaf)       # stays logged in the whole time
dpw = register(dave, f"dave{RUN}@galaxynet.org")
auth(dave, dpw)
for c in (alice, bob, carol):
    c.send("QUIT :bye")
time.sleep(1)
wait_until = time.time() + EXPIRE + 100
while time.time() < wait_until:
    root.drain(5); dave.drain(5); net.drain(1); hub.drain(1)
r = ask(root, "NS", f"INFO carol{RUN}", r"not registered|isn't registered")
r = ask(root, "NS", f"INFO alice{RUN}", rf"alice{RUN}")
check("alice (approved) is still registered", "not registered" not in r and "isn't registered" not in r, r)
r = ask(root, "NS", f"INFO bob{RUN}", rf"bob{RUN}")
check("bob (ADD) is still registered", "not registered" not in r and "isn't registered" not in r, r)
r = ask(root, "NS", f"INFO dave{RUN}", rf"dave{RUN}")
check("dave (logged in all along) is still registered", "not registered" not in r and "isn't registered" not in r, r)

finish()
