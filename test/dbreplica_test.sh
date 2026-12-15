#!/bin/sh
# dbreplica_test.sh - the database cluster across machines, as on the real
# network: a PostgreSQL primary in Toronto and a live copy in Utah, simulated on
# this machine. Each "machine" is a copy of the project with its own Compose
# project and network, its ports on its own address (10.99.0.1, .2, .3 on lo).
# Runs: replication and dbproxy on both machines, migrate from the single
# database, Toronto lost and db-cluster.sh takeover in Utah, Toronto back (it
# waits) and rejoin, back home (Toronto takes over again, Utah rejoins, then
# Toronto runs without Utah), a third machine (db-cluster.sh add) and an
# automatic failover with three nodes. Removes it all at the end.
# Needs root (addresses on lo), the galaxynet/db-pgsql and galaxynet/dbproxy
# images, and secrets/galaxynet.env.
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
SIM=${SIM:-/tmp/galaxynet-dbsim}
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }
ip_of() { case "$1" in tor) echo 10.99.0.1 ;; uta) echo 10.99.0.2 ;; third) echo 10.99.0.3 ;; esac; }
node_of() { case "$1" in tor) echo db-toronto ;; uta) echo db-utah ;; third) echo db-third ;; esac; }
# run a command in a machine's directory, as that machine
on() {
	m=$1; shift
	(cd "$SIM/$m" && COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:net-test.yml \
		COMPOSE_PROJECT_NAME="gnsim-$m" "$@")
}
dc() { m=$1; shift; on "$m" docker compose "$@"; }
up() {   # up M service...: start them, and say why when they do not start
	m=$1; shift
	for t in 1 2; do
		out=$(dc "$m" up -d "$@" 2>&1) && return 0
		sleep 5
	done
	echo "$out" | grep -iE "error|fail" | tail -3; return 1
}
# sql M 'query': through that machine's dbproxy, as services would
sql() {
	m=$1; shift
	dc "$m" exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h dbproxy -U "$DB_USER" -d "$DB_NAME" -tAq -c "$1" 2>&1
}
# api M path: Patroni's answer on that machine's node (200 or not)
api() { dc "$1" exec -T dbnode python3 -c 'import sys, urllib.request
try: print(urllib.request.urlopen(sys.argv[1], timeout=3).status)
except Exception as e: print(getattr(e, "code", "down"))' "http://127.0.0.1:8008/$2" 2>/dev/null; }
wait_for() {   # wait_for SECONDS M path: until api M path is 200
	t=$1; m=$2; p=$3
	for i in $(seq 1 $((t / 2))); do [ "$(api "$m" "$p")" = 200 ] && return 0; sleep 2; done
	return 1
}

machine() {   # machine NAME: a copy of the project for it
	m=$1; d="$SIM/$m"
	mkdir -p "$d"
	tar -C "$SRC" --exclude=./.git --exclude=./web --exclude=./.test --exclude=./backups \
		--exclude=./.env.local --exclude=./docker-compose.override.yml -cf - . | tar -C "$d" -xf -
	n=$(echo "$m" | tr -dc '0-9'); case "$m" in tor) n=31 ;; uta) n=32 ;; third) n=33 ;; esac
	printf 'networks:\n  galaxynet:\n    ipam:\n      config: !override [{ subnet: 172.%s.0.0/16 }]\n' "$n" > "$d/net-test.yml"
	# each machine's dbproxy stats page on its own address (Compose reads it from .env)
	sed -i "s|^DBPROXY_STATS=.*|DBPROXY_STATS=$(ip_of "$m"):8404|" "$d/.env"
	cat > "$d/.env.local" <<EOF
# test: the machines are 10.99.0.1 (Toronto), .2 (Utah) and .3 (a third one)
DB_NODE_DB_TORONTO_ADDRESS=10.99.0.1
DB_NODE_DB_UTAH_ADDRESS=10.99.0.2
DB_NODE_DB_THIRD_ADDRESS=10.99.0.3
SERVER_HUB_NA_ADDRESS=10.99.0.1
SERVER_TORONTO_ADDRESS=10.99.0.1
SERVER_HUB_NA2_ADDRESS=10.99.0.2
SERVER_UTAH_ADDRESS=10.99.0.2
# two nodes without a witness (dbwitness_test.sh runs the witness)
DB_WITNESS=
EOF
}
cleanup() {
	for m in tor uta third; do
		[ -d "$SIM/$m" ] && dc "$m" down -v --remove-orphans >/dev/null 2>&1
		# volumes of services in other profiles (the single database) too
		docker volume ls -q --filter "label=com.docker.compose.project=gnsim-$m" | xargs -r docker volume rm >/dev/null 2>&1
	done
	rm -rf "$SIM"
	for i in 1 2 3; do ip addr del 10.99.0.$i/32 dev lo 2>/dev/null; done
}

[ -f secrets/galaxynet.env ] || { echo "secrets/galaxynet.env is missing: ./setup.sh first"; exit 1; }
set -a; . ./.env; . secrets/galaxynet.env; set +a
unset DBPROXY_STATS   # each machine has its own (in its .env), which an exported one would override
[ "${SERVICES_DB:-}" = pgsql ] && [ "${DB_CLUSTER:-}" = cluster ] || { echo "this test runs .env's cluster (SERVICES_DB=pgsql, DB_CLUSTER=cluster)"; exit 1; }
cleanup
for i in 1 2 3; do ip addr add 10.99.0.$i/32 dev lo; done
machine tor; machine uta

echo "== the cluster: Toronto (db-toronto) and Utah (db-utah), dbproxy on both"
on tor ./scripts/compose-servers.sh --services services --no-db --db-node db-toronto --db-bind 10.99.0.1 hub-na toronto >/dev/null || bad "compose-servers in Toronto"
on uta ./scripts/compose-servers.sh --services services2 --no-db --db-node db-utah --db-bind 10.99.0.2 hub-na2 utah >/dev/null || bad "compose-servers in Utah"
echo "== Toronto has the single database, with data"
dc tor --profile db run -d --rm --no-deps --name gnsim-single -e DB_CLUSTER=single db >/dev/null
for i in $(seq 1 90); do docker logs gnsim-single 2>&1 | grep -q "^db: pgsql ready" && break; sleep 1; done
docker exec -i -e PGPASSWORD="$DB_PASSWORD" gnsim-single psql -h 127.0.0.1 -U "$DB_USER" -d "$DB_NAME" -q \
	-c "CREATE TABLE notes (id serial PRIMARY KEY, txt text)" -c "INSERT INTO notes (txt) VALUES ('from the single database')" \
	&& ok "a table in the single database" || bad "could not write to the single database"
docker stop gnsim-single >/dev/null

up tor dbnode dbproxy || bad "start in Toronto"
wait_for 90 tor primary && ok "Toronto is the primary" || bad "Toronto did not become the primary"
up uta dbnode dbproxy || bad "start in Utah"
wait_for 120 uta replica && ok "Utah is a replica" || bad "Utah did not become a replica"
on tor ./scripts/db-cluster.sh status

echo "== migrate: the single database into the cluster"
on tor ./scripts/db-cluster.sh migrate || bad "migrate"
[ "$(sql uta "SELECT txt FROM notes WHERE id = 1")" = "from the single database" ] && ok "Utah's dbproxy reads the migrated data" || bad "migrated data through Utah's dbproxy"
sql uta "INSERT INTO notes (txt) VALUES ('written in Utah')" >/dev/null
sleep 2
n=$(dc uta exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h 127.0.0.1 -U "$DB_USER" -d "$DB_NAME" -tAq -c "SELECT count(*) FROM notes" 2>&1)
[ "$n" = 2 ] && ok "Utah's copy has the write made through Utah's dbproxy (sent to Toronto)" || bad "Utah's copy has $n rows"

echo "== Toronto is lost"
dc tor stop dbnode dbproxy >/dev/null 2>&1
sleep 5
on uta ./scripts/db-cluster.sh takeover >/dev/null 2>&1 && bad "takeover without --yes off a terminal" || ok "takeover asks first"
on uta ./scripts/db-cluster.sh takeover --yes || bad "takeover"
[ "$(api uta primary)" = 200 ] && ok "Utah is the primary" || bad "Utah is not the primary"
sql uta "INSERT INTO notes (txt) VALUES ('written while Toronto was down')" >/dev/null
[ "$(sql uta "SELECT count(*) FROM notes")" = 3 ] && ok "writes go on in Utah" || bad "no writes in Utah"

echo "== Toronto comes back: it waits, then rejoins"
dc tor start dbnode dbproxy >/dev/null 2>&1
sleep 20
[ "$(api tor primary)" != 200 ] && ok "Toronto did not start as a second primary" || bad "two primaries"
dc tor logs dbnode 2>&1 | grep -q "rejoin" && ok "Toronto says to run rejoin" || bad "no rejoin hint in Toronto's log"
on tor ./scripts/db-cluster.sh rejoin || bad "rejoin"
n=$(dc tor exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h 127.0.0.1 -U "$DB_USER" -d "$DB_NAME" -tAq -c "SELECT count(*) FROM notes" 2>&1)
[ "$n" = 3 ] && ok "Toronto caught up (3 rows)" || bad "Toronto has $n rows"
on tor ./scripts/db-cluster.sh switchover db-nosuch >/dev/null 2>&1 && bad "switchover to a node that is not streaming" || ok "switchover refuses a node that is not streaming"

echo "== back home: Toronto the primary, with the cluster state"
dc uta stop dbnode >/dev/null 2>&1
on tor ./scripts/db-cluster.sh takeover --yes >/dev/null || bad "takeover in Toronto"
[ "$(api tor primary)" = 200 ] && ok "Toronto is the primary" || bad "Toronto is not the primary"
on uta ./scripts/db-cluster.sh rejoin >/dev/null || bad "rejoin in Utah"
[ "$(api uta replica)" = 200 ] && ok "Utah follows Toronto" || bad "Utah is not a replica"
grep -q DB_ETCD_NODES "$SIM/tor/.env.local" "$SIM/uta/.env.local" && bad "DB_ETCD_NODES left in .env.local" || ok "both machines are back on .env's cluster state"
[ "$(sql tor "SELECT count(*) FROM notes")" = 3 ] && ok "nothing lost on the way (3 rows)" || bad "rows lost"
dc uta stop dbnode >/dev/null 2>&1
sleep 40
sql tor "INSERT INTO notes (txt) VALUES ('Utah down, Toronto carries on')" >/dev/null
[ "$(sql tor "SELECT count(*) FROM notes")" = 4 ] && ok "Utah down: Toronto still takes writes" || bad "Toronto stopped without Utah"
dc uta start dbnode >/dev/null 2>&1
wait_for 90 uta replica && ok "Utah back, as a replica" || bad "Utah did not come back"
on tor ./scripts/db-cluster.sh status

echo "== a third machine: db-cluster.sh add"
on tor ./scripts/db-cluster.sh add db-third 10.99.0.3 >/dev/null || bad "add in Toronto"
sleep 20
on uta ./scripts/db-cluster.sh add db-third 10.99.0.3 >/dev/null || bad "add in Utah"
sleep 20
machine third
on third ./scripts/db-cluster.sh add db-third 10.99.0.3 >/dev/null || bad "add on the third machine"
on third ./scripts/compose-servers.sh --services none --no-db --db-node db-third --db-bind 10.99.0.3 >/dev/null || bad "compose-servers on the third machine"
up third dbnode || bad "start on the third machine"
wait_for 150 third replica && ok "the third node is a replica" || bad "the third node did not join"
m=$(dc third exec -T dbnode sh -c 'ETCDCTL_API=3 etcdctl --endpoints=http://127.0.0.1:2379 member list' 2>&1 | wc -l)
[ "$m" = 3 ] && ok "etcd has 3 members" || bad "etcd has $m members"
on tor ./scripts/db-cluster.sh status

echo "== three nodes: the primary's machine dies, and nobody has to do anything"
P=""; for x in tor uta third; do [ "$(api "$x" primary)" = 200 ] && P=$x; done
[ -n "$P" ] || bad "no primary"
dc "$P" kill dbnode >/dev/null 2>&1
sleep 40
N=""; for x in tor uta third; do [ "$x" != "$P" ] && [ "$(api "$x" primary)" = 200 ] && N=$x; done
[ -n "$N" ] && ok "$(node_of "$N") took over from $(node_of "$P") by itself" || bad "no automatic failover"
for x in tor uta; do [ "$x" = "$P" ] && continue; q=$x; done
sql "$q" "INSERT INTO notes (txt) VALUES ('after the automatic failover')" >/dev/null
[ "$(sql "$q" "SELECT count(*) FROM notes")" = 5 ] && ok "dbproxy sends writes to the new primary" || bad "writes after the failover"
dc "$P" start dbnode >/dev/null 2>&1
wait_for 90 "$P" replica && ok "$(node_of "$P") is back, as a replica" || bad "$(node_of "$P") did not come back"

cleanup
[ $rc = 0 ] && echo "DB REPLICA TEST PASSED" || echo "DB REPLICA TEST FAILED"
exit $rc
