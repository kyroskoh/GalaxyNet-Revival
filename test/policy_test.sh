#!/bin/sh
# policy_test.sh - OS SERVER allow/deny policy on the standard 3-server network.
# Runs on the Docker host, recreates the stack with short timers and a FRESH
# services database (test networks only!), then restores the normal stack.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
mkdir -p .test; ENV=$(mktemp .test/policy.XXXXXX.env)
cat "$GALAXYNET_ENV" > "$ENV"
cat >> "$ENV" <<'X'
LINK_AUTOCONNECT=yes
LINK_CHECK_INTERVAL=5
LINK_MAX_BACKOFF=40
SERVERPOLICY_FLOOD_CONNECTS=12
SERVERPOLICY_FLOOD_ACTION=deny
SERVERPOLICY_FLOOD_DENY_TIME=10m
SERVERPOLICY_REQUIREOPER_GRACE=20s
X
export GALAXYNET_ENV="$ENV"
set -a; . "$ENV"; . secrets/galaxynet.env; set +a
STATE=$(mktemp -d /tmp/policy-state.XXXXXX)
chmod 777 "$STATE"
py() {
	docker compose run --rm -T --entrypoint python3 -v "$PWD/test:/t:ro" -v "$STATE:/state" test /t/policy_test.py "$@" \
		--oper-pass "$OPER_PASSWORD" --root "$OPER_NICK" --sg2-pass "${SERVER_SG2_ADMIN_PASSWORD:-}" > "$STATE/out" 2>&1
	rc=$?; grep -v ' Container ' "$STATE/out"; return $rc
}

docker compose stop services >/dev/null 2>&1
docker compose rm -f services >/dev/null 2>&1
docker volume rm -f galaxynet_services-data >/dev/null 2>&1
docker compose up -d --force-recreate hub sg1 sg2 services >/dev/null 2>&1
sleep 20
py main; rc1=$?
docker compose restart services >/dev/null 2>&1
sleep 15
py persist; rc2=$?

rm -rf "$ENV" "$STATE"
unset GALAXYNET_ENV
docker compose up -d --force-recreate hub sg1 sg2 services >/dev/null 2>&1
[ $rc1 -eq 0 ] && [ $rc2 -eq 0 ]
