"""
webchat_browser.py - the web chat from a real browser (Playwright), run by
webchat_test.sh on the example network:
  webchat_browser.py URL IRC_HOST:TLS_PORT OPER_PASSWORD GATEWAY_IP CHANNEL

A watcher on IRC (an oper, so WHOIS shows real addresses) sits in CHANNEL; the
browser connects with the defaults, and the test checks that it joins with SSL,
through WEBIRC (its own address, not the gateway's), and that messages go both
ways.
"""
import re, socket, ssl, sys, time
from playwright.sync_api import sync_playwright

url, irc, operpw, gw, chan = sys.argv[1:6]
host, port = irc.rsplit(":", 1)
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ok   " if ok else "  FAIL ") + name + ("" if ok or not detail else f": {detail}"))
    if not ok:
        fails += 1


ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
s = ctx.wrap_socket(socket.create_connection((host, int(port)), timeout=5))
buf = [""]


def send(line):
    s.sendall((line + "\r\n").encode())


def read(secs, pat):
    end = time.time() + secs
    while time.time() < end:
        try:
            d = s.recv(8192).decode(errors="replace")
        except socket.timeout:
            continue
        buf[0] += d
        for l in d.split("\r\n"):
            if l.startswith("PING"):
                send("PONG" + l[4:])
        m = re.search(pat, buf[0])
        if m:
            return m
    return None


watch = "wcwatch" + str(int(time.time()) % 10000)
send(f"NICK {watch}")
send("USER w 0 * :w")
check("watcher on IRC", read(20, r" 001 ") is not None)
send(f"OPER admin {operpw}")
check("watcher is an oper", read(5, r" 381 ") is not None)
send(f"JOIN {chan}")
read(5, r" 366 ")

with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_context(ignore_https_errors=True, viewport={"width": 1100, "height": 760}).new_page()
    resp = pg.goto(url)
    check("the page loads over HTTPS", resp is not None and resp.ok and url.startswith("https://"))
    pg.wait_for_timeout(2500)
    check("no server, port or SSL fields: the network is locked", pg.locator('input[name="host"]').count() == 0)
    nick_field = pg.locator('input[name="nick"]')
    check("a nick is offered", bool(re.match(r"Galaxy\d{4}$", nick_field.input_value() or "")), nick_field.input_value())
    check(f"{chan} is joined by default", pg.locator('input[name="join"]').input_value() == chan)
    pg.locator('button[type="submit"]').click()
    m = read(30, r":(Galaxy\d+)!\S+ JOIN :?" + re.escape(chan))
    nick = m.group(1) if m else ""
    check(f"the browser's user joins {chan}", bool(nick))
    send(f"WHOIS {nick}")
    read(5, r" 318 ")
    who = {k: "" for k in ("378", "671", "320")}
    for l in buf[0].split("\r\n"):
        m2 = re.search(r" (378|671|320) " + watch + " " + re.escape(nick) + r" :(.*)", l)
        if m2:
            who[m2.group(1)] = m2.group(2)
    check("it reached the server with SSL", "Secure Connection" in who["671"], who["671"])
    check("WEBIRC: the server sees the browser's address, not the gateway's",
          gw not in who["378"] and "connecting from" in who["378"], who["378"])
    check("it is in the webirc-users group", "webirc-users" in who["320"], who["320"])
    pg.wait_for_timeout(1500)
    pg.locator("#input").fill("hello from the web")
    pg.keyboard.press("Enter")
    check("a message from the browser reaches IRC", read(10, r"PRIVMSG " + re.escape(chan) + " :hello from the web") is not None)
    send(f"PRIVMSG {chan} :hello browser")
    pg.wait_for_timeout(2500)
    check("a message from IRC shows in the browser", pg.get_by_text("hello browser").count() > 0)
    b.close()
send("QUIT")
sys.exit(1 if fails else 0)
