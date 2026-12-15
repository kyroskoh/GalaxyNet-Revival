#!/bin/sh
# dbwitness_test.sh - two database nodes and a witness, as on the real network:
# Toronto (primary), Utah (copy) and a third machine that only votes, simulated
# on this host like dbreplica_test.sh (each machine a project on 10.99.0.x).
# Starts as two nodes with the cluster state in Toronto, then adds the witness
# (as on a running network), and checks: the cluster state on all three; an
# automatic failover when Toronto's node dies, and Toronto back as a replica by
# itself; a primary cut off from the other two machines stopping (no second
# primary) and following again once reconnected; the witness down without
# harm; takeover refused while the cluster can decide. Removes it all after.
# Needs root (addresses on lo, iptables), the galaxynet/db-pgsql and
# galaxynet/dbproxy images, and secrets/galaxynet.env.
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
SIM=${SIM:-/tmp/galaxynet-dbwit}
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }
ip_of() { case "$1" in tor) echo 10.99.0.1 ;; uta) echo 10.99.0.2 ;; wit) echo 10.99.0.3 ;; esac; }
net_of() { case "$1" in tor) echo 31 ;; uta) echo 32 ;; wit) echo 33 ;; esac; }
on() { m=$1; shift; (cd "$SIM/$m" && COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:net-test.yml COMPOSE_PROJECT_NAME="gnwit-$m" "$@"); }
dc() { m=$1; shift; on "$m" docker compose "$@"; }
up() { m=$1; shift; for t in 1 2; do out=$(dc "$m" up -d "$@" 2>&1) && return 0; sleep 5; done; echo "$out" | grep -iE "error|fail" | tail -3; return 1; }
sql() { m=$1; shift; dc "$m" exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h dbproxy -U "$DB_USER" -d "$DB_NAME" -tAq -c "$1" 2>&1; }
# write M 'text': a row through M's dbproxy, retried while it finds the new primary (as services do)
write() { for i in $(seq 1 15); do sql "$1" "INSERT INTO notes (txt) VALUES ('$2')" >/dev/null && return 0; sleep 2; done; return 1; }
api() { dc "$1" exec -T dbnode python3 -c 'import sys, urllib.request
try: print(urllib.request.urlopen(sys.argv[1], timeout=3).status)
except Exception as e: print(getattr(e, "code", "down"))' "http://127.0.0.1:8008/$2" 2>/dev/null; }
wait_for() { t=$1; m=$2; p=$3; for i in $(seq 1 $((t / 2))); do [ "$(api "$m" "$p")" = 200 ] && return 0; sleep 2; done; return 1; }
primaries() { n=""; for x in tor uta; do [ "$(api "$x" primary)" = 200 ] && n="$n $x"; done; echo $n; }
members() { dc "$1" exec -T dbnode sh -c 'ETCDCTL_API=3 etcdctl --endpoints=http://127.0.0.1:2379 --dial-timeout=3s member list' 2>/dev/null | grep -c started; }
# cut machine M off from the other two (and back): its containers' traffic to and from theirs
cut() {
	a=172.$(net_of "$1").0.0/16
	for o in tor uta wit; do
		[ "$o" = "$1" ] && continue
		b=172.$(net_of "$o").0.0/16
		iptables -$2 DOCKER-USER -s "$a" -d "$b" -j DROP
		iptables -$2 DOCKER-USER -s "$b" -d "$a" -j DROP
	done
}

machine() {
	m=$1; d="$SIM/$m"; mkdir -p "$d"
	tar -C "$SRC" --exclude=./.git --exclude=./web --exclude=./.test --exclude=./backups \
		--exclude=./.env.local --exclude=./docker-compose.override.yml -cf - . | tar -C "$d" -xf -
	[ "$m" = wit ] && rm -rf "$d/secrets"     # the witness gets no secrets
	sed -i "s|^DBPROXY_STATS=.*|DBPROXY_STATS=$(ip_of "$m"):8404|" "$d/.env"
	printf 'networks:\n  galaxynet:\n    ipam:\n      config: !override [{ subnet: 172.%s.0.0/16 }]\n' "$(net_of "$m")" > "$d/net-test.yml"
	cat > "$d/.env.local" <<EOF
DB_NODE_DB_TORONTO_ADDRESS=10.99.0.1
DB_NODE_DB_UTAH_ADDRESS=10.99.0.2
DB_NODE_DB_WITNESS_ADDRESS=10.99.0.3
SERVER_HUB_NA_ADDRESS=10.99.0.1
SERVER_TORONTO_ADDRESS=10.99.0.1
SERVER_HUB_NA2_ADDRESS=10.99.0.2
SERVER_UTAH_ADDRESS=10.99.0.2
EOF
}
cleanup() {
	for m in tor uta wit; do cut "$m" D 2>/dev/null; cut "$m" D 2>/dev/null; done
	for m in tor uta wit; do
		[ -d "$SIM/$m" ] && dc "$m" down -v --remove-orphans >/dev/null 2>&1
		docker volume ls -q --filter "label=com.docker.compose.project=gnwit-$m" | xargs -r docker volume rm >/dev/null 2>&1
	done
	rm -rf "$SIM"
	for i in 1 2 3; do ip addr del 10.99.0.$i/32 dev lo 2>/dev/null; done
}

[ -f secrets/galaxynet.env ] || { echo "secrets/galaxynet.env is missing: ./setup.sh first"; exit 1; }
set -a; . ./.env; . secrets/galaxynet.env; set +a
unset DBPROXY_STATS
[ "${SERVICES_DB:-}" = pgsql ] && [ "${DB_CLUSTER:-}" = cluster ] && [ -n "${DB_WITNESS:-}" ] || { echo "this test runs .env's cluster with a witness (SERVICES_DB=pgsql, DB_CLUSTER=cluster, DB_WITNESS)"; exit 1; }
cleanup
for i in 1 2 3; do ip addr add 10.99.0.$i/32 dev lo; done
machine tor; machine uta; machine wit

echo "== two nodes, the cluster state in Toronto only (the network before the witness)"
for m in tor uta; do echo "DB_WITNESS=" >> "$SIM/$m/.env.local"; done
on tor ./scripts/compose-servers.sh --services services --no-db --db-node db-toronto --db-bind 10.99.0.1 hub-na toronto >/dev/null || bad "compose-servers in Toronto"
on uta ./scripts/compose-servers.sh --services services2 --no-db --db-node db-utah --db-bind 10.99.0.2 hub-na2 utah >/dev/null || bad "compose-servers in Utah"
up tor dbnode dbproxy || bad "start in Toronto"
wait_for 90 tor primary && ok "Toronto is the primary" || bad "Toronto did not become the primary"
up uta dbnode dbproxy || bad "start in Utah"
wait_for 120 uta replica && ok "Utah is a replica" || bad "Utah is not a replica"
for i in $(seq 1 15); do sql tor "CREATE TABLE IF NOT EXISTS notes (id serial PRIMARY KEY, txt text)" >/dev/null && break; sleep 2; done
write tor "before the witness" && ok "a table and a row through Toronto's dbproxy" || bad "no table through Toronto's dbproxy"
[ "$(members tor)" = 1 ] && ok "one etcd member (Toronto)" || bad "etcd has $(members tor) members"

echo "== the witness joins"
on wit ./scripts/compose-servers.sh --db-witness --db-bind 10.99.0.3 >/dev/null || bad "compose-servers --db-witness"
[ -f "$SIM/wit/secrets/galaxynet.env" ] && ! grep -q PASSWORD "$SIM/wit/secrets/galaxynet.env" && ok "the witness has no secrets" || bad "secrets on the witness"
grep -q '"10.99.0.3:2379:2379","10.99.0.3:2380:2380"]' "$SIM/wit/docker-compose.override.yml" && ok "the witness publishes 2379 and 2380 only" || bad "the witness's ports"
up wit dbnode || bad "start the witness"
sleep 15
[ "$(members tor)" = 2 ] && ok "the witness joined the cluster state" || bad "etcd has $(members tor) members"
for m in uta tor; do sed -i '/^DB_WITNESS=$/d' "$SIM/$m/.env.local"; done
dc uta up -d --force-recreate --no-deps dbnode >/dev/null 2>&1
wait_for 120 uta replica && ok "Utah restarted with the witness, a replica" || bad "Utah did not come back"
[ "$(members tor)" = 3 ] && ok "three etcd members: Toronto, Utah, the witness" || bad "etcd has $(members tor) members"
dc tor up -d --force-recreate --no-deps dbnode >/dev/null 2>&1
sleep 30
p=$(primaries); [ "$(echo $p | wc -w)" = 1 ] && ok "Toronto restarted with the witness, one primary ($p)" || bad "primaries: '$p'"
[ "$p" = tor ] || on tor ./scripts/db-cluster.sh switchover db-toronto >/dev/null 2>&1
wait_for 60 tor primary && ok "Toronto is the primary" || bad "Toronto is not the primary"
wait_for 90 uta replica || bad "Utah is not a replica"
st=$(on tor ./scripts/db-cluster.sh status 2>&1)
echo "$st" | grep -q "db-witness: up" && ok "status shows the witness" || bad "status: $st"
st=$(on wit ./scripts/db-cluster.sh status 2>&1)
echo "$st" | grep -q "the witness: it holds no database" && echo "$st" | grep -q "db-toronto: up" && ok "status on the witness" || bad "status on the witness: $st"

echo "== takeover is refused while the cluster can decide"
out=$(on uta ./scripts/db-cluster.sh takeover --yes 2>&1) && bad "takeover ran" || { echo "$out" | grep -q "fails over by itself" && ok "takeover refused: the cluster fails over by itself" || bad "takeover: $out"; }

echo "== Toronto's node dies: Utah takes over by itself"
dc tor kill dbnode >/dev/null 2>&1
t0=$(date +%s)
wait_for 90 uta primary && ok "Utah became the primary by itself in $(( $(date +%s) - t0 )) s" || bad "no automatic failover"
write uta "Toronto down" || bad "write: Toronto down"
[ "$(sql uta "SELECT count(*) FROM notes")" = 2 ] && ok "writes go on through Utah's dbproxy" || bad "no writes in Utah"
dc tor start dbnode >/dev/null 2>&1
wait_for 120 tor replica && ok "Toronto came back as a replica by itself" || bad "Toronto did not come back"
sleep 3
n=$(dc tor exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h 127.0.0.1 -U "$DB_USER" -d "$DB_NAME" -tAq -c "SELECT count(*) FROM notes" 2>&1)
[ "$n" = 2 ] && ok "Toronto has the writes made while it was down" || bad "Toronto has $n rows"

echo "== the primary (Utah) is cut off from Toronto and the witness"
cut uta A
dc uta exec -T dbnode sh -c 'ETCDCTL_API=3 etcdctl --endpoints=http://10.99.0.3:2379 --dial-timeout=2s endpoint health' >/dev/null 2>&1 \
	&& bad "Utah still reaches the witness: the cut did not work" || ok "Utah is cut off"
wait_for 90 tor primary && ok "Toronto took over (with the witness's vote)" || bad "Toronto did not take over"
sleep 10
[ "$(api uta primary)" != 200 ] && ok "Utah, cut off, is no longer the primary: never two" || bad "two primaries"
write tor "during the cut" || bad "write: during the cut"
cut uta D
wait_for 120 uta replica && ok "reconnected, Utah follows Toronto by itself" || bad "Utah did not follow"
# a replica replays what it missed: up to a minute for the row
for i in $(seq 1 30); do
	n=$(dc uta exec -T -e PGPASSWORD="$DB_PASSWORD" dbnode psql -h 127.0.0.1 -U "$DB_USER" -d "$DB_NAME" -tAq -c "SELECT count(*) FROM notes" 2>&1)
	[ "$n" = 3 ] && break; sleep 2
done
[ "$n" = 3 ] && ok "Utah has the write made during the cut" || bad "Utah has $n rows"

echo "== the witness is down: nothing changes"
dc wit stop dbnode >/dev/null 2>&1
sleep 30
[ "$(primaries)" = tor ] && ok "Toronto is still the only primary" || bad "primaries: '$(primaries)'"
write uta "witness down" || bad "write: witness down"
[ "$(sql uta "SELECT count(*) FROM notes")" = 4 ] && ok "writes go on" || bad "writes with the witness down"
dc wit start dbnode >/dev/null 2>&1
sleep 15
[ "$(members tor)" = 3 ] && ok "the witness is back" || bad "etcd has $(members tor) members"
on tor ./scripts/db-cluster.sh status

cleanup
[ $rc = 0 ] && echo "DB WITNESS TEST PASSED" || echo "DB WITNESS TEST FAILED"
exit $rc
