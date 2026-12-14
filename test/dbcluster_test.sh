#!/bin/sh
# dbcluster_test.sh [pgsql|mysql] - services on a 3-node database cluster, on a
# TEST network: starts the cluster and dbproxy, runs services and services2 on
# it, kills the node that takes writes (services carry on), stops services
# (services2 takes over and has everything, including what was written while
# the database failed over), starts the dead node again. Then puts it all back.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
ENGINE=${1:-pgsql}
mkdir -p .test/out; ENV=$(mktemp .test/dbcluster.XXXXXX.env)
cat "$GALAXYNET_ENV" > "$ENV"; printf 'SERVICES_DB=%s\nDB_CLUSTER=cluster\nDB_HOST=\n' "$ENGINE" >> "$ENV"
export GALAXYNET_ENV="$ENV" SERVICES_DB="$ENGINE"
./scripts/db-cluster.sh init >/dev/null
set -a; . "$ENV"; . secrets/galaxynet.env; set +a
rm -f .test/out/dbcluster.json
step() {
	docker compose run --rm -T --entrypoint python3 -v "$PWD/test:/test:ro" -v "$PWD/.test/out:/out" test \
		/test/dbcluster_test.py --step "$1" "$2" --leaf sg1:6667 --hub sg2:6667 --oper-pass "$OPER_PASSWORD" 2>&1 \
		| grep -v ' Container ' | tee -a .test/out/dbcluster.log
}
writer() {   # the node that takes writes now
	if [ "$ENGINE" = pgsql ]; then
		./scripts/db-cluster.sh status 2>/dev/null | awk -F'|' '/Leader/ {gsub(/ /, "", $2); print $2}'
	else
		curl -fsS "http://${DBPROXY_STATS:-127.0.0.1:8404}/;csv" | awk -F, '$1=="database" && $18=="UP" {print $2; exit}'
	fi
}
: > .test/out/dbcluster.log
rc=0
echo "== a $ENGINE cluster: db1, db2, db3 and dbproxy"
docker compose --profile dbcluster up -d db1 db2 db3 dbproxy >/dev/null 2>&1
for i in $(seq 1 60); do w=$(writer); [ -n "$w" ] && break; sleep 3; done
./scripts/db-cluster.sh status
[ -n "$w" ] || { echo "the cluster did not come up"; rc=1; }

echo "== services and services2 on the cluster"
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
sleep 10
docker compose --profile failover up -d --no-deps --force-recreate services2 >/dev/null 2>&1
step register alpha | grep -q "ALL PASSED" || rc=1

W=$(writer)
if [ -z "$W" ]; then
	echo "no node takes writes: stopping here"; rc=1
else
echo "== $W takes writes: kill it"
docker compose kill "$W" >/dev/null 2>&1
sleep 25
./scripts/db-cluster.sh status
echo "   now writing to: $(writer)"
step register beta | grep -q "ALL PASSED" || rc=1
step check alpha,beta | grep -q "ALL PASSED" || rc=1

echo "== services stops: services2 takes over, from the cluster"
docker compose stop services >/dev/null 2>&1
step check alpha,beta | grep -q "ALL PASSED" || rc=1

echo "== $W starts again and catches up"
docker compose --profile dbcluster start "$W" >/dev/null 2>&1
sleep 30
./scripts/db-cluster.sh status
docker compose start services >/dev/null 2>&1
sleep 25
step check alpha,beta | grep -q "ALL PASSED" || rc=1
docker compose logs --no-log-prefix services services2 2>/dev/null | grep "failover\[" | tail -6
fi

echo "== back to SERVICES_DB from .env"
docker compose --profile failover --profile dbcluster stop services2 db1 db2 db3 dbproxy >/dev/null 2>&1
unset GALAXYNET_ENV SERVICES_DB
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
rm -f "$ENV"
grep -E "FAIL" .test/out/dbcluster.log | head
[ $rc = 0 ] && echo "DB CLUSTER TEST PASSED" || echo "DB CLUSTER TEST FAILED"
exit $rc
