#!/bin/sh
# failover_test.sh [mysql|pgsql] - services failover on a TEST network: switches
# services to a shared database (SERVICES_DB, mysql by default), starts db and services2, stops
# services and checks that services2 takes over with the same data, starts
# services again and checks it takes back over. Then puts SERVICES_DB back.
# Runs on the Docker host, after ./setup.sh (needs DB_PASSWORD in secrets).
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
mkdir -p .test/out; ENV=$(mktemp .test/failover.XXXXXX.env)
ENGINE=${1:-mysql}
cat "$GALAXYNET_ENV" > "$ENV"; echo "SERVICES_DB=$ENGINE" >> "$ENV"
export GALAXYNET_ENV="$ENV"
set -a; . "$ENV"; . secrets/galaxynet.env; set +a
[ -n "${DB_PASSWORD:-}" ] || { echo "DB_PASSWORD is missing from secrets/galaxynet.env"; exit 1; }
run() {
	docker compose run --rm -T --entrypoint python3 -v "$PWD/test:/test:ro" -v "$PWD/.test/out:/out" test \
		/test/failover_test.py --phase "$1" --leaf sg1:6667 --hub sg2:6667 --oper-pass "$OPER_PASSWORD" 2>&1 | grep -v ' Container '
}
rc=0
echo "== db ($ENGINE), services and services2 on the shared database"
docker compose --profile db up -d --build db >/dev/null 2>&1
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
sleep 10
docker compose --profile failover up -d --no-deps --force-recreate services2 >/dev/null 2>&1
run before | tee .test/out/fo1.log; grep -q "ALL PASSED" .test/out/fo1.log || rc=1

echo "== services stops: services2 takes over"
docker compose stop services >/dev/null 2>&1
run failover | tee .test/out/fo2.log; grep -q "ALL PASSED" .test/out/fo2.log || rc=1
docker compose logs --no-log-prefix services2 2>/dev/null | grep failover | tail -4

echo "== services starts again: it takes back over"
docker compose start services >/dev/null 2>&1
sleep 25
run failback | tee .test/out/fo3.log; grep -q "ALL PASSED" .test/out/fo3.log || rc=1
docker compose logs --no-log-prefix services2 2>/dev/null | grep failover | tail -2

echo "== back to SERVICES_DB from .env"
docker compose --profile failover --profile db stop services2 db >/dev/null 2>&1
unset GALAXYNET_ENV
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
rm -f "$ENV"
[ $rc = 0 ] && echo "FAILOVER TEST PASSED" || echo "FAILOVER TEST FAILED"
exit $rc
