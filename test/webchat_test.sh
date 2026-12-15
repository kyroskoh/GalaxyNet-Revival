#!/bin/sh
# webchat_test.sh - the web chat (webchat/) on the example network: started with
# compose-servers.sh --webchat, the leaves given WEBIRC by reload.sh, then a
# real browser (Playwright, on this host) connects through it to sg1 with SSL
# (webchat_browser.py). Puts .env.local, secrets/galaxynet.env and the server
# containers back as they were at the end.
# Needs python3 with playwright and chromium on this host, and the
# galaxynet/webchat image (docker compose build webchat).
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
set -a; . "$GALAXYNET_ENV"; . secrets/galaxynet.env; set +a
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }
cp .env.local /tmp/webchat-test.env.local; cp secrets/galaxynet.env /tmp/webchat-test.secrets
restore() {
	cp /tmp/webchat-test.env.local .env.local; cp /tmp/webchat-test.secrets secrets/galaxynet.env
	docker compose rm -sf webchat >/dev/null 2>&1
	./scripts/compose-servers.sh >/dev/null && ./scripts/reload.sh >/dev/null
}
trap restore EXIT
export WEBCHAT_PUBLISH=127.0.0.1:19443
printf '# webchat_test.sh\nWEBCHAT_IRC_HOST=sg1\nWEBCHAT_HOST=chat.galaxynet.cc\n' >> .env.local
echo "== the web chat on this machine"
grep -v WEBCHAT_WEBIRC_PASSWORD secrets/galaxynet.env > /tmp/webchat-test.s && cp /tmp/webchat-test.s secrets/galaxynet.env
out=$(./scripts/compose-servers.sh --webchat 2>&1) || bad "compose-servers --webchat: $out"
echo "$out" | grep -q "Made WEBCHAT_WEBIRC_PASSWORD" && grep -q '^WEBCHAT_WEBIRC_PASSWORD=.\{32\}$' secrets/galaxynet.env \
	&& ok "a WEBIRC password made in secrets/galaxynet.env" || bad "no WEBIRC password"
grep -q "^WEBCHAT_HERE=yes" .env.local && ok "remembered in .env.local" || bad "WEBCHAT_HERE"
docker compose up -d webchat >/dev/null 2>&1 || bad "start webchat"
./scripts/reload.sh >/dev/null || bad "reload.sh"
for s in sg1 sg2; do
	docker compose exec -T "$s" grep -q "^webirc {" /opt/unrealircd/conf/topology.conf && ok "$s takes WEBIRC" || bad "$s has no webirc block"
done
docker compose exec -T hub grep -q "^webirc {" /opt/unrealircd/conf/topology.conf && bad "the hub has a webirc block" || ok "the hub has none (it takes no users)"
for i in $(seq 1 20); do docker compose logs webchat 2>&1 | grep -q "Available at https" && break; sleep 1; done
docker compose logs webchat 2>&1 | grep -q "sg1:+6697 (SSL" && ok "it connects users to sg1 on +6697 with SSL" || bad "webchat's target"
docker compose logs webchat 2>&1 | grep -q "WEBIRC: on" && ok "WEBIRC on" || bad "WEBIRC off"
docker compose logs webchat 2>&1 | grep -q "self-signed certificate for chat.galaxynet.cc" && ok "no certificate yet: a self-signed one, and a hint" || bad "certificate"
gw=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(docker compose ps -q webchat)")
echo "== a browser"
python3 test/webchat_browser.py https://127.0.0.1:19443/ 127.0.0.1:6697 "$OPER_PASSWORD" "$gw" "${HELP_CHANNEL:-#Cservice}" || rc=1

echo "== a new certificate: reload.sh restarts the web chat"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj "/CN=chat.galaxynet.cc" \
	-keyout secrets/tls/webchat.key.pem -out secrets/tls/webchat.cert.pem 2>/dev/null
./scripts/reload.sh | grep -q "restarted webchat" && ok "restarted" || bad "not restarted"
sleep 8
docker compose logs webchat 2>&1 | tail -20 | grep -q "certificate from secrets/tls/webchat.cert.pem" && ok "it uses secrets/tls/webchat.cert.pem" || bad "certificate not taken"
./scripts/reload.sh | grep -q "restarted webchat" && bad "restarted again with the same certificate" || ok "not restarted when nothing changed"
rm -f secrets/tls/webchat.key.pem secrets/tls/webchat.cert.pem

[ $rc = 0 ] && echo "WEBCHAT TEST PASSED" || echo "WEBCHAT TEST FAILED"
exit $rc
