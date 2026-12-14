#!/bin/sh
# perm_test.sh - nick expiry and NS PERM on the standard network.
# Runs on the Docker host. Recreates services with a short expiry and an EMPTY
# database (test networks only!), adds two test opers, then puts things back.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
mkdir -p .test; ENV=$(mktemp .test/perm.XXXXXX.env)
cat "$GALAXYNET_ENV" > "$ENV"
cat >> "$ENV" <<'X'
NICK_EXPIRE=2m
EXPIRE_CHECK_INTERVAL=20s
X
export GALAXYNET_ENV="$ENV"
set -a; . "$ENV"; . secrets/galaxynet.env; set +a
NETPW=TestNetAdm1n$$; HUBPW=TestHubAdm1n$$
./scripts/oper.sh add tnet netadmin '*' "$NETPW" >/dev/null 2>&1
./scripts/oper.sh add thub hubadmin hub "$HUBPW" >/dev/null 2>&1

docker compose stop services >/dev/null 2>&1
docker compose rm -f services >/dev/null 2>&1
docker volume rm -f galaxynet_services-data >/dev/null 2>&1
docker compose up -d --no-deps services >/dev/null 2>&1
sleep 8
docker compose exec -T services grep -E '^\s*(expire|expiretimeout) = ' /opt/anope/conf/nickserv.conf /opt/anope/conf/services.conf | head -3
docker compose run --rm -T -e TEST_NETADMIN_PASS="$NETPW" -e TEST_HUBADMIN_PASS="$HUBPW" -e NICK_EXPIRE_SECONDS=120 \
	--entrypoint python3 -v "$PWD/test:/test:ro" test /test/perm_test.py --leaf sg1:6667 --hub sg2:6667 \
	--oper-nick "$OPER_NICK" --oper-pass "$OPER_PASSWORD" > "$ENV.out" 2>&1
rc=$?
grep -v ' Container ' "$ENV.out"

./scripts/oper.sh del tnet >/dev/null 2>&1; ./scripts/oper.sh del thub >/dev/null 2>&1
rm -f "$ENV" "$ENV.out"
unset GALAXYNET_ENV
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
exit $rc
