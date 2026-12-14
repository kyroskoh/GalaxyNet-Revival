#!/bin/sh
# letsencrypt_test.sh - scripts/letsencrypt.sh against Pebble, Let's Encrypt's
# test CA, with real DNS-01 challenges (pebble-challtestsrv is the DNS), on the
# running TEST network (hub, sg1, sg2). Like Let's Encrypt today, Pebble's
# certificates are for TLS servers only (no client authentication).
#
#   test/letsencrypt_test.sh
#
# Needs Pebble: PEBBLE_SRC (a checkout of github.com/letsencrypt/pebble, for
# its config and test CA) and PEBBLE_BIN (pebble and pebble-challtestsrv,
# built with "go build ./cmd/..."). Without them it clones and builds Pebble
# into .test/pebble (needs git and Go).
# The servers' certificates and fingerprints are put back at the end.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
T=.test/acme-test
mkdir -p .test
rm -rf "$T"; mkdir -p "$T/backup"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL  $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | tail -n 12 | sed 's/^/        /'; }
check() { if eval "$2"; then ok "$1"; else bad "$1" "${OUT:-}"; fi; }

# ---- Pebble -----------------------------------------------------------------
if [ -z "${PEBBLE_SRC:-}" ] || [ -z "${PEBBLE_BIN:-}" ]; then
	PEBBLE_SRC=.test/pebble; PEBBLE_BIN=.test/pebble/bin
	if [ ! -x "$PEBBLE_BIN/pebble" ]; then
		echo "building Pebble in $PEBBLE_SRC"
		rm -rf "$PEBBLE_SRC"
		git clone -q --depth 1 https://github.com/letsencrypt/pebble.git "$PEBBLE_SRC" || exit 1
		(cd "$PEBBLE_SRC" && GOFLAGS=-mod=vendor go build -o bin/ ./cmd/...) || exit 1
	fi
fi
PEBBLE_SRC=$(cd "$PEBBLE_SRC" && pwd); PEBBLE_BIN=$(cd "$PEBBLE_BIN" && pwd)
"$PEBBLE_BIN/pebble-challtestsrv" -management :8055 -dnsserver :8053 -http01 "" -https01 "" -tlsalpn01 "" -doh "" > "$T/challtestsrv.log" 2>&1 &
CHALL=$!
(cd "$PEBBLE_SRC" && PEBBLE_VA_NOSLEEP=1 PEBBLE_WFE_NONCEREJECT=0 exec "$PEBBLE_BIN/pebble" \
	-config test/config/pebble-config.json -dnsserver 127.0.0.1:8053) > "$T/pebble.log" 2>&1 &
PEB=$!
for i in $(seq 1 30); do curl -sk https://127.0.0.1:14000/dir >/dev/null 2>&1 && break; sleep 1; done

# ---- the network's certificates, put back at the end -----------------------
cp -a secrets/tls "$T/backup/tls"
cp -a secrets/galaxynet.env "$T/backup/galaxynet.env"
restore() {
	trap - EXIT
	echo "== putting the certificates back"
	rm -rf secrets/tls; cp -a "$T/backup/tls" secrets/tls
	cp -a "$T/backup/galaxynet.env" secrets/galaxynet.env
	docker compose up -d --force-recreate hub sg1 sg2 >/dev/null 2>&1
	kill $PEB $CHALL 2>/dev/null
}
trap restore EXIT
trap 'exit 1' INT TERM HUP

# the test's settings: .env with CERT_MODE=acme and Pebble as the CA
ENVF="$T/acme.env"
{ cat .env; cat <<EOF
CERT_MODE=acme
ACME_SERVER=https://127.0.0.1:14000/dir
ACME_CA_BUNDLE=$PEBBLE_SRC/test/certs/pebble.minica.pem
ACME_DNS=dns_challtest
ACME_DNS_SLEEP=1
ACME_HOME=$(pwd)/$T/home
ACME_RETRY_WAIT=1h
EOF
} > "$ENVF"
mkdir -p "$T/home/dnsapi"; cp test/acme/dns_challtest.sh "$T/home/dnsapi/"
export GALAXYNET_ENV="$ENVF"
LE() { OUT=$(./scripts/letsencrypt.sh "$@" 2>&1); RC=$?; echo "$OUT" >> "$T/run.log"; return 0; }
. ./scripts/network-defaults.sh >/dev/null 2>&1 || true
D=$(grep '^NETWORK_DOMAIN=' "$ENVF" | tail -1 | cut -d= -f2); D=${D:-galaxynet.cc}
SG1=sg1.$D; SG2=sg2.$D; IRC=irc.$D
issuer() { openssl x509 -in "secrets/tls/$1.cert.pem" -noout -issuer; }
serial() { openssl x509 -in "secrets/tls/$1.cert.pem" -noout -serial; }
names() { openssl x509 -in "secrets/tls/$1.cert.pem" -noout -ext subjectAltName | tail -n +2 | tr -d ' '; }
fp() { grep "^$(echo "$1" | tr a-z A-Z)_SPKIFP=" secrets/galaxynet.env | cut -d= -f2; }
served() { # the certificate the host sees on a port
	openssl s_client -connect "127.0.0.1:$1" </dev/null 2>/dev/null | openssl x509 -noout -issuer 2>/dev/null
}
linked() { # linked <server name> [timeout]: is it on the network (/LINKS from sg2's users)
	python3 - "$1" "${2:-90}" <<'PY'
import socket, sys, time
want, end = sys.argv[1], time.time() + int(sys.argv[2])

def talk(s, until):
    buf, t = b"", time.time() + 20
    while time.time() < t:
        buf += s.recv(4096)
        for line in buf.split(b"\r\n"):
            if line.startswith(b"PING "):
                s.sendall(b"PONG " + line[5:] + b"\r\n")
        if until in buf:
            return buf
    return buf

while time.time() < end:
    try:
        s = socket.create_connection(("127.0.0.1", 6668), timeout=10)
        s.sendall(b"NICK lt%d\r\nUSER lt 0 * :t\r\n" % (int(time.time() * 10) % 100000))
        talk(s, b" 376 ") if b" 422 " not in talk(s, b" 001 ") else None
        s.sendall(b"LINKS\r\n")
        b = talk(s, b" 365 ")
        s.close()
        if (" " + want + " ").encode() in b:
            sys.exit(0)
    except OSError:
        pass
    time.sleep(3)
sys.exit(1)
PY
}

echo "== refusals and settings"
GALAXYNET_ENV=./.env LE renew sg1
check "CERT_MODE=selfsigned is refused (setup.sh would overwrite)" 'echo "$OUT" | grep -q "set CERT_MODE=acme"'
sed 's/^ACME_DNS=dns_challtest$/ACME_DNS=/' "$ENVF" > "$T/nodns.env"; GALAXYNET_ENV="$T/nodns.env" LE renew sg1
check "no ACME_DNS: told what to set" 'echo "$OUT" | grep -q "set ACME_DNS"'
sed 's/^ACME_DNS=dns_challtest$/ACME_DNS=dns_nosuch/' "$ENVF" > "$T/nodns.env"; GALAXYNET_ENV="$T/nodns.env" LE renew sg1
check "an unknown DNS API is refused" 'echo "$OUT" | grep -q "no dns_nosuch.sh"'
sed 's|^ACME_HOME=.*|ACME_HOME="/tmp/a b"|' "$ENVF" > "$T/space.env"
GALAXYNET_ENV="$T/space.env" LE status sg1
check "an ACME_HOME with a space is refused (acme.sh can't use it)" 'echo "$OUT" | grep -q "spaces"'
sed 's|^ACME_SERVER=.*|ACME_SERVER=letsencrypt_prod|' "$ENVF" > "$T/srv.env"; GALAXYNET_ENV="$T/srv.env" LE status sg1
check "an unknown ACME_SERVER is refused" 'echo "$OUT" | grep -q "ACME_SERVER must be"'
LE cron
check "cron prints a twice-daily crontab line" 'echo "$OUT" | grep -Eq "^[0-9]+ 3,15 \* \* \* cd .* renew"'
OUT=$(./scripts/issue-cert.sh sg1 2>&1)
check "issue-cert.sh in acme mode renews a self-signed certificate, same key" 'echo "$OUT" | grep -q "until scripts/letsencrypt.sh replaces it" && [ "$(fp sg1)" = "$(grep ^SG1_SPKIFP= $T/backup/galaxynet.env | cut -d= -f2)" ]'
LE status sg1
check "status: a self-signed certificate is due (exit 1)" '[ $RC = 1 ] && echo "$OUT" | grep -q "due: it is self-signed"'

echo "== first certificates for the leaves running here (ACME_SERVERS=local)"
keysums() { sha256sum secrets/tls/*.key.pem | grep -v "/$1.key.pem" | sort; }
FP1=$(fp sg1); FP2=$(fp sg2); K0=$(keysums none)
LE renew
check "renew issues sg1 and sg2" '[ $RC = 0 ] && issuer sg1 | grep -q Pebble && issuer sg2 | grep -q Pebble'
check "the hub is left alone (no users connect to it)" '! issuer hub | grep -q Pebble && ! echo "$OUT" | grep -q "^hub:"'
check "names: the server and irc.<domain>" '[ "$(names sg1)" = "DNS:$SG1,DNS:$IRC" ]'
check "no key file changed at all (each server's, and every other one in secrets/tls)" '[ "$(keysums none)" = "$K0" ]'
check "the keys are kept: the fingerprints the hubs pin did not change" '[ "$(fp sg1)" = "$FP1" ] && [ "$(fp sg2)" = "$FP2" ]'
check "each server presents its new certificate after the reload" '[ "$(echo "$OUT" | grep -c "presents the new certificate")" = 2 ]'
check "users on 6697 get it (sg1)" 'served 6697 | grep -q Pebble'
check "a chain is included" '[ "$(grep -c "BEGIN CERTIFICATE" secrets/tls/sg1.cert.pem)" -ge 2 ]'
check "like Let's Encrypt's, it is for servers only (no clientAuth)" '! openssl x509 -in secrets/tls/sg1.cert.pem -noout -ext extendedKeyUsage | grep -q "Client"'
check "the old certificate is kept as .prev" '[ -f secrets/tls/sg1.cert.pem.prev ]'
docker compose restart sg1 >/dev/null 2>&1
check "sg1 links again with it after a restart (server links pin the key)" 'linked $SG1 120'
LE renew
check "a second run renews nothing" '[ $RC = 0 ] && [ "$(echo "$OUT" | grep -c "fine until")" = 2 ]'
LE status sg1 sg2
check "status: all fine (exit 0)" '[ $RC = 0 ] && echo "$OUT" | grep -q "names: $IRC $SG1"'
S1=$(serial sg1); LE renew --force sg1
check "--force renews now" '[ $RC = 0 ] && [ "$(serial sg1)" != "$S1" ]'

echo "== names"
{ cat "$ENVF"; echo "CERT_WILDCARD=yes"; echo "CERT_EXTRA_SANS=IP:203.0.113.7,2001:db8::1,irc2.galaxynet.lan,bad.*.$D,www.$D"; } > "$T/names.env"
GALAXYNET_ENV="$T/names.env" LE renew sg1
check "a change of names makes it due" 'echo "$OUT" | grep -q "the names changed"'
check "CERT_WILDCARD=yes adds *.<domain> and <domain>" 'names sg1 | grep -q "DNS:\*\.$D" && names sg1 | grep -q "DNS:$D,\|DNS:$D$"'
check "CERT_EXTRA_SANS: a public name is added" 'names sg1 | grep -q "DNS:www.$D"'
check "IPv4 and IPv6 addresses, private names and bad wildcards are left out, with a reason" \
	'[ "$(echo "$OUT" | grep -c "leaving out")" = 4 ] && ! names sg1 | grep -q "lan\|203\|db8\|bad"'
LE renew sg1
check "back to the usual names" 'echo "$OUT" | grep -q "the names changed" && [ "$(names sg1)" = "DNS:$SG1,DNS:$IRC" ]'

echo "== other hosts and keys"
LE issue webchat "webchat.$D"
check "a host that is not a server gets its own key and certificate" '[ $RC = 0 ] && issuer webchat | grep -q Pebble && [ -f secrets/tls/webchat.key.pem ]'
check "... with a note on where to use it" 'echo "$OUT" | grep -q "not an IRC server"'
LE renew webchat
check "renew finds its names in the certificate" '[ $RC = 0 ] && echo "$OUT" | grep -q "webchat: fine until"'
LE issue nosuch
check "a host with no names is refused" 'echo "$OUT" | grep -q "give its names"'
cp secrets/tls/sg1.key.pem secrets/tls/dup.key.pem
LE issue dup "dup.$D"
check "a key shared with another server is refused" '[ $RC != 0 ] && echo "$OUT" | grep -q "same key"'
rm -f secrets/tls/dup.*
openssl genpkey -algorithm ed25519 -out secrets/tls/edkey.key.pem 2>/dev/null
LE issue edkey "edkey.$D"
check "a key type the CA does not take is refused" 'echo "$OUT" | grep -q "accepts EC P-256 / P-384 or RSA"'
rm -f secrets/tls/edkey.*
OUT=$(./scripts/issue-cert.sh sg1 2>&1)
check "issue-cert.sh never overwrites a certificate from the CA" 'echo "$OUT" | grep -q "is from a CA, so it is kept" && issuer sg1 | grep -q Pebble'

echo "== failures and retries"
# a name not validated before: CAs reuse recent validations, so only a new name needs the TXT record now
{ cat "$ENVF"; echo "CERT_EXTRA_SANS=new$$.$D"; } > "$T/fail.env"
S2=$(serial sg2); export CHALLTEST_FAIL=yes; GALAXYNET_ENV="$T/fail.env" LE renew sg2; unset CHALLTEST_FAIL
check "a failed validation fails the run, with the CA's reason and a hint" '[ $RC != 0 ] && echo "$OUT" | grep -q "FAILED" && echo "$OUT" | grep -q "did not see the TXT record"'
check "... and the certificate in use is untouched" '[ "$(serial sg2)" = "$S2" ] && served 6698 | grep -q Pebble'
GALAXYNET_ENV="$T/fail.env" LE renew sg2
check "the next run waits ACME_RETRY_WAIT (the CA limits failed validations)" '[ $RC != 0 ] && echo "$OUT" | grep -q "waiting until"'
LE status sg2
check "status shows the failure" 'echo "$OUT" | grep -q "the last try failed"'
LE renew --force sg2
check "--force tries at once (the usual names), and success clears the failure" '[ $RC = 0 ] && [ "$(serial sg2)" != "$S2" ] && [ ! -f $T/home/state/sg2.failed ]'

echo "== lifetimes and the CA"
{ cat "$ENVF"; echo "ACME_PROFILE=shortlived"; } > "$T/short.env"
GALAXYNET_ENV="$T/short.env" LE issue sg2
D2=$(( ( $(date -d "$(openssl x509 -in secrets/tls/sg2.cert.pem -noout -enddate | cut -d= -f2)" +%s) - $(date +%s) ) / 86400 ))
check "ACME_PROFILE=shortlived: a 6-day certificate" '[ $RC = 0 ] && [ $D2 -le 6 ]'
GALAXYNET_ENV="$T/short.env" LE renew sg2
check "it renews when a third of its life is left, not before" 'echo "$OUT" | grep -q "sg2: fine until"'
{ cat "$T/short.env"; echo "ACME_RENEW_DAYS=7"; } > "$T/short7.env"
GALAXYNET_ENV="$T/short7.env" LE status sg2
check "status: past its renewal time (ACME_RENEW_DAYS=7) is exit 1" '[ $RC = 1 ] && echo "$OUT" | grep -q "due: renewal time"'
GALAXYNET_ENV="$T/short7.env" LE renew sg2
check "... and renew renews it" '[ $RC = 0 ] && echo "$OUT" | grep -q "renewal time"'
sed 's|^ACME_SERVER=.*|ACME_SERVER=https://localhost:14000/dir|' "$ENVF" > "$T/ca2.env"
GALAXYNET_ENV="$T/ca2.env" LE renew sg1
check "a new ACME_SERVER (staging to production) makes it due" '[ $RC = 0 ] && echo "$OUT" | grep -q "ACME_SERVER changed"'

echo "== a new key, and revoking"
FP2=$(fp sg2); K0=$(keysums sg2); LE issue --new-key sg2
check "--new-key changes sg2's key only" '[ "$(keysums sg2)" = "$K0" ]'
check "--new-key: a new key and fingerprint, written to secrets/galaxynet.env" '[ $RC = 0 ] && [ "$(fp sg2)" != "$FP2" ] && echo "$OUT" | grep -q "the key changed"'
check "... and the servers here reloaded, so the hub pins it" 'echo "$OUT" | grep -q "reloaded the servers here" && echo "$OUT" | grep -q "sg2 presents the new certificate"'
docker compose restart sg2 >/dev/null 2>&1
check "sg2 links again with its new key" 'linked $SG2 120'
LE revoke sg2
check "revoke" '[ $RC = 0 ] && echo "$OUT" | grep -q "revoked"'
LE revoke hub
check "a self-signed certificate can't be revoked" 'echo "$OUT" | grep -q "nothing to revoke"'

echo "== reloading safely, locking, credentials"
cp secrets/tls/sg2.cert.pem "$T/sg2.cert.pem"; cp secrets/tls/sg1.cert.pem secrets/tls/sg2.cert.pem
OUT=$(docker compose exec -T sg2 /galaxynet/scripts/regen.sh 2>&1)
check "regen.sh keeps the certificate in use when the new one does not match the key" 'echo "$OUT" | grep -q "does not match" && served 6698 | grep -q Pebble'
cp "$T/sg2.cert.pem" secrets/tls/sg2.cert.pem
mkdir -p "$T/home/lock"; sleep 300 & SLEEPER=$!; echo $SLEEPER > "$T/home/lock/pid"
LE status sg1
check "one run at a time" 'echo "$OUT" | grep -q "another run (pid $SLEEPER)"'
kill $SLEEPER; wait $SLEEPER 2>/dev/null; LE status sg1
check "a stale lock is removed" 'echo "$OUT" | grep -q "stale lock" && [ ! -d $T/home/lock ]'
echo "EXAMPLE_TOKEN=x" > "$T/home/dns.env"; chmod 644 "$T/home/dns.env"
LE renew sg1
check "a readable credentials file is made private" 'echo "$OUT" | grep -q "made .*dns.env private" && [ "$(stat -c %a $T/home/dns.env)" = 600 ]'
check "the acme.sh client is the pinned commit" '[ "$(git -C $T/home/client rev-parse HEAD)" = "$(sed -n "s/^ACME_SH_COMMIT=//p" scripts/letsencrypt.sh)" ]'

echo
if [ $FAIL = 0 ]; then echo "ALL PASSED ($PASS checks)"; exit 0; fi
echo "$FAIL CHECK(S) FAILED ($PASS passed)"; exit 1
