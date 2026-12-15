#!/bin/sh
# db-cluster.sh - the services' database as a cluster (DB_CLUSTER=cluster):
# PostgreSQL with Patroni and etcd (SERVICES_DB=pgsql), or MariaDB Galera (mysql).
#
#   ./scripts/db-cluster.sh init           passwords, DB_CLUSTER=cluster, next steps
#   ./scripts/db-cluster.sh up             all three nodes and dbproxy on this machine
#   ./scripts/db-cluster.sh node           this machine's node (DB_NODE_ID) only
#   ./scripts/db-cluster.sh status         the nodes, who takes writes, dbproxy's view
#   ./scripts/db-cluster.sh switchover N   pgsql: make node N the primary
#   ./scripts/db-cluster.sh takeover       pgsql, two nodes: the primary's machine is gone for
#                                          good: this machine's copy becomes the primary
#   ./scripts/db-cluster.sh rejoin         pgsql: after a takeover, this node follows the new primary
#   ./scripts/db-cluster.sh migrate [--replace]   copy the single database (db) into the cluster
#   ./scripts/db-cluster.sh add NODE ADDRESS      a new node (e.g. a third machine): adds it to
#                                          DB_NODES in .env and restarts this machine's node; run it
#                                          on every machine that has a node, then start the new one
#   ./scripts/db-cluster.sh bootstrap N    mysql: start the cluster from node N (all were down)
#
# Docs: docs/DEPLOYMENT.md, "Database cluster"; docs/MAINTENANCE.md.
set -eu
cd "$(dirname "$0")/.."
ENVF=${GALAXYNET_ENV:-./.env}
case "$ENVF" in /*|./*) ;; *) ENVF="./$ENVF" ;; esac
SEC=secrets/galaxynet.env
load() { set -a; . "$ENVF"; [ -f "$SEC" ] && . "$SEC"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; set +a; }
load
ENGINE=${SERVICES_DB:-flatfile}
rnd() { LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c "$1"; }
setenv() {   # setenv FILE KEY VALUE: replace or append KEY=VALUE
	if grep -q "^$2=" "$1"; then sed -i "s|^$2=.*|$2=$3|" "$1"; else echo "$2=$3" >> "$1"; fi
}
need_engine() { case "$ENGINE" in mysql|pgsql) ;; *) echo "set SERVICES_DB=pgsql (or mysql) in $ENVF first"; exit 1 ;; esac; }
nodes_here() { docker compose ps --status running --format '{{.Service}}' db1 db2 db3 dbnode 2>/dev/null || true; }
LOCAL=.env.local
setlocal() {   # setlocal KEY VALUE in this machine's .env.local
	[ -f "$LOCAL" ] || echo "# This machine only (never committed)" > "$LOCAL"
	if grep -q "^$1=" "$LOCAL"; then sed -i "s|^$1=.*|$1=$2|" "$LOCAL"; else echo "$1=$2" >> "$LOCAL"; fi
}
up_() { echo "$1" | tr 'a-z.-' 'A-Z__'; }
naddr() { eval "a=\${DB_NODE_$(up_ "$1")_ADDRESS:-}"; echo "${a:-$1}"; }
here_node() {   # this machine's node (compose-servers.sh --db-node)
	[ "${DB_NODE_HERE:-no}" = yes ] && [ -n "${DB_NODE_ID:-}" ] || { echo "no cluster node on this machine (scripts/compose-servers.sh --db-node <node>)"; exit 1; }
	nodes_here | grep -qx dbnode || { echo "this machine's node ($DB_NODE_ID) is not running: docker compose up -d dbnode"; exit 1; }
	echo "$DB_NODE_ID"
}
in_node() { docker compose exec -T dbnode "$@"; }
answers() { # answers <url>: 0 when it gives 200 (asked from this machine's node)
	in_node python3 -c 'import sys, urllib.request
try: sys.exit(0 if urllib.request.urlopen(sys.argv[1], timeout=3).status == 200 else 1)
except Exception: sys.exit(1)' "$1" 2>/dev/null
}
default_etcd() {   # where the cluster state is by .env alone, without this machine's .env.local
	e=$(sed -n 's/^DB_ETCD_NODES=//p' "$ENVF" | tr -d '"' | tr ',' ' ')
	[ -n "$e" ] && { echo $e; return; }
	n=$(echo "${DB_NODES:-db1,db2,db3}" | tr ',' ' ')
	v=$(echo $n ${DB_WITNESS:-})    # the witness votes too
	if [ "$(echo $v | wc -w)" -ge 3 ]; then echo $v; else echo $n | awk '{print $1}'; fi
}
set_etcd() {   # set_etcd NODE: the cluster state is on NODE; no line in .env.local when that is the default
	if [ "$(default_etcd)" = "$1" ]; then [ -f "$LOCAL" ] && sed -i '/^DB_ETCD_NODES=/d' "$LOCAL"; DB_ETCD_NODES=""
	else setlocal DB_ETCD_NODES "$1"; fi
}
etcd_nodes() {
	e=$(echo "${DB_ETCD_NODES:-}" | tr ',' ' ')
	[ -n "$e" ] && { echo $e; return; }
	n=$(echo "${DB_NODES:-db1,db2,db3}" | tr ',' ' ')
	v=$(echo $n ${DB_WITNESS:-})    # the witness votes too
	if [ "$(echo $v | wc -w)" -ge 3 ]; then echo $v; else echo $n | awk '{print $1}'; fi
}
any_node() { n=$(nodes_here | head -1); [ -n "$n" ] || { echo "no database node runs on this machine"; exit 1; }; echo "$n"; }
streaming() {   # streaming <node>: 0 when it streams from the primary with nothing left to replay
	docker compose exec -T "$(any_node)" setpriv --reuid=postgres --regid=postgres --init-groups \
		timeout 20 patronictl -c /run/postgresql/patroni.yml list -f json 2>/dev/null | python3 -c 'import json, sys
m = [x for x in json.load(sys.stdin) if x.get("Member") == sys.argv[1]]
sys.exit(0 if m and m[0].get("State") == "streaming" and m[0].get("Lag in MB", 1) == 0 else 1)' "$1"
}

case "${1:-}" in
init)
	need_engine
	[ -f "$SEC" ] || { echo "no $SEC: run ./setup.sh first"; exit 1; }
	for k in DB_PASSWORD DB_ADMIN_PASSWORD DB_REPLICATION_PASSWORD; do
		grep -q "^$k=." "$SEC" || { setenv "$SEC" "$k" "$(rnd 24)"; echo "wrote $k to $SEC"; }
	done
	setenv "$ENVF" DB_CLUSTER cluster
	echo "DB_CLUSTER=cluster in $ENVF ($ENGINE: $([ "$ENGINE" = pgsql ] && echo "PostgreSQL, Patroni and etcd" || echo "MariaDB Galera"))"
	cat <<TXT

Next, either
  everything on this machine:   ./scripts/db-cluster.sh up
                                and COMPOSE_PROFILES=failover,dbcluster in $ENVF
or one node per machine:        in $ENVF set DB_NODES and DB_NODE_<ID>_ADDRESS for each
                                node, copy $ENVF and secrets/ to every machine, then on each
                                one: scripts/compose-servers.sh --db-node <its node> (with its
                                servers and --services as usual); dbproxy runs with services.
Then: docker compose up -d, and ./scripts/db-cluster.sh status. A single database to copy in:
./scripts/db-cluster.sh migrate.
TXT
	;;
up)
	need_engine
	docker compose --profile dbcluster up -d --build db1 db2 db3 dbproxy
	echo "started db1, db2, db3 and dbproxy; check with ./scripts/db-cluster.sh status" ;;
node)
	need_engine
	docker compose --profile dbnode up -d --build dbnode
	echo "started node ${DB_NODE_ID:-db1}; check with ./scripts/db-cluster.sh status" ;;
status)
	need_engine
	n=$(any_node)
	if [ "$ENGINE" = pgsql ]; then
		docker compose exec -T "$n" setpriv --reuid=postgres --regid=postgres --init-groups \
			timeout 20 patronictl -c /run/postgresql/patroni.yml list 2>/dev/null \
			|| { [ "${DB_NODE_ID:-}" = "${DB_WITNESS:-}" ] && echo "(the witness: it holds no database)"; }
		# the cluster state: a failover needs most of these members up
		e=$(etcd_nodes)
		if [ "$(echo $e | wc -w)" -ge 2 ]; then
			echo "cluster state (etcd), a majority needed to fail over:"
			for m in $e; do
				docker compose exec -T "$n" env ETCDCTL_API=3 etcdctl --endpoints="http://$(naddr "$m"):2379" --dial-timeout=3s endpoint health >/dev/null 2>&1 \
					&& echo "  $m: up" || echo "  $m: not answering"
			done
		fi
	else
		for n in $(nodes_here); do
			docker compose exec -T "$n" mariadb --protocol=socket -N -B -e \
				"SELECT '$n', MAX(IF(VARIABLE_NAME='WSREP_LOCAL_STATE_COMMENT', VARIABLE_VALUE, NULL)),
				 CONCAT('cluster size ', MAX(IF(VARIABLE_NAME='WSREP_CLUSTER_SIZE', VARIABLE_VALUE, NULL))),
				 MAX(IF(VARIABLE_NAME='WSREP_CLUSTER_STATUS', VARIABLE_VALUE, NULL))
				 FROM information_schema.GLOBAL_STATUS WHERE VARIABLE_NAME LIKE 'WSREP_%'" 2>/dev/null \
				|| echo "$n	not answering"
		done
	fi
	# dbproxy's view: which node services are sent to
	if docker compose ps --status running --format '{{.Service}}' dbproxy 2>/dev/null | grep -q dbproxy; then
		stats=${DBPROXY_STATS:-127.0.0.1:8404}
		echo "dbproxy (http://$stats/):"
		# the node services are sent to: the first one up that is not a backup, else the first backup up
		curl -fsS "http://$stats/;csv" 2>/dev/null | awk -F, '$1=="database" && $2!="FRONTEND" && $2!="BACKEND" {
			n++; name[n] = $2; up[n] = ($18 ~ /^UP/); bck[n] = ($21 == 1) }
			END { for (i = 1; i <= n; i++) if (up[i] && !bck[i] && !use) use = i
			      for (i = 1; i <= n; i++) if (up[i] && !use) use = i
			      for (i = 1; i <= n; i++) print "  " name[i] ": " (i == use ? "services are sent here" : (up[i] ? "standing by" : "not taking writes"))
			      if (!n) exit 1 }' || echo "  stats not reachable"
	fi ;;
switchover)
	need_engine
	[ "$ENGINE" = pgsql ] || { echo "Galera has no primary: every node takes writes (dbproxy picks the first synced one)"; exit 1; }
	[ -n "${2:-}" ] || { echo "usage: db-cluster.sh switchover <node>"; exit 1; }
	n=$(any_node)
	# a node still catching up would become the primary without the newest writes
	streaming "$2" || { echo "$2 is not streaming from the primary with nothing left to replay (yet): see db-cluster.sh status"; exit 1; }
	docker compose exec -T "$n" setpriv --reuid=postgres --regid=postgres --init-groups \
		patronictl -c /run/postgresql/patroni.yml switchover --candidate "$2" --force ;;
takeover)
	[ "$ENGINE" = pgsql ] || { echo "takeover is for PostgreSQL; a Galera node that is left starts with: db-cluster.sh bootstrap <node>"; exit 1; }
	me=$(here_node)
	force=no; [ "${2:-}" = --yes ] && force=yes
	# refuse while anything that decides the primary still answers: then it is a switchover
	for n in $(etcd_nodes); do
		[ "$n" = "$me" ] && continue
		in_node env ETCDCTL_API=3 etcdctl --endpoints="http://$(naddr "$n"):2379" --dial-timeout=3s endpoint health >/dev/null 2>&1 \
			&& { if [ -n "${DB_WITNESS:-}" ]; then echo "The cluster state on $n still answers: the cluster fails over by itself (db-cluster.sh status), no takeover needed"; else echo "The cluster state on $n still answers: no takeover needed (or use: db-cluster.sh switchover $me)"; fi; exit 1; }
	done
	for n in $(echo "$DB_NODES" | tr ',' ' '); do
		[ "$n" = "$me" ] && continue
		answers "http://$(naddr "$n"):8008/primary" && { echo "$n still answers as the primary: stop it first, or use: db-cluster.sh switchover $me"; exit 1; }
	done
	answers "http://127.0.0.1:8008/primary" && { echo "$me is already the primary"; exit 0; }
	cat <<TXT
Takeover: $me becomes the primary, with the cluster state on this machine.
Do this only when the primary's machine is gone, or stopped and kept stopped: if it
came back on its own while cut off from here, there would be two primaries. When it
returns, its database waits (it sees that $me took over); then run on it:
  ./scripts/db-cluster.sh rejoin
TXT
	if [ "$force" = no ]; then
		[ -t 0 ] || { echo "Not on a terminal: add --yes to confirm"; exit 1; }
		printf 'Type takeover to go on: '; read -r answer; [ "$answer" = takeover ] || { echo "Nothing changed."; exit 1; }
	fi
	set_etcd "$me"
	in_node rm -rf /var/lib/galaxynet-db/etcd
	docker compose up -d --force-recreate --no-deps dbnode >/dev/null
	printf 'waiting for %s to become the primary' "$me"
	for i in $(seq 1 60); do sleep 2; answers "http://127.0.0.1:8008/primary" && { echo " - done"; break; }; printf .; done
	answers "http://127.0.0.1:8008/primary" || { echo; echo "$me did not become the primary: docker compose logs dbnode"; exit 1; }
	docker compose ps --status running --format '{{.Service}}' dbproxy 2>/dev/null | grep -q dbproxy && docker compose restart dbproxy >/dev/null
	if [ -n "${DB_ETCD_NODES:-}" ]; then echo "Services here reach it through dbproxy. The cluster state now lives here (DB_ETCD_NODES=$me in $LOCAL)."
	else echo "Services here reach it through dbproxy. The cluster state is here again, as in .env."; fi ;;
rejoin)
	[ "$ENGINE" = pgsql ] || { echo "rejoin is for PostgreSQL; a Galera node rejoins by itself"; exit 1; }
	me=${DB_NODE_ID:-}; [ "${DB_NODE_HERE:-no}" = yes ] && [ -n "$me" ] || { echo "no cluster node on this machine"; exit 1; }
	docker compose up -d --no-deps dbnode >/dev/null 2>&1 || true
	primary=""
	for n in $(echo "$DB_NODES" | tr ',' ' '); do
		[ "$n" = "$me" ] && continue
		answers "http://$(naddr "$n"):8008/primary" && { primary=$n; break; }
	done
	[ -n "$primary" ] || { echo "No other node answers as the primary: nothing to follow"; exit 1; }
	echo "$primary is the primary: $me follows it (its old data is rewound to match)"
	set_etcd "$primary"
	docker compose stop dbnode >/dev/null
	docker compose run --rm --no-deps -T --entrypoint rm dbnode -rf /var/lib/galaxynet-db/etcd
	docker compose up -d --force-recreate --no-deps dbnode >/dev/null
	printf 'waiting for %s to follow %s' "$me" "$primary"
	# done once it streams from the new primary, on its timeline, with nothing left to replay
	for i in $(seq 1 90); do
		sleep 2
		streaming "$me" && { echo " - done"; break; }; printf .
	done
	streaming "$me" || { echo; echo "not yet: docker compose logs dbnode"; exit 1; }
	if [ "$(default_etcd)" = "$me" ]; then
		cat <<TXT
To make $me the primary again, with the cluster state back here (a minute without writes):
  on $primary's machine:  docker compose stop dbnode
  here:                   ./scripts/db-cluster.sh takeover
  on $primary's machine:  ./scripts/db-cluster.sh rejoin
(a switchover alone would leave the cluster state on $primary: then $me could not run without it)
TXT
	fi ;;
migrate)
	need_engine
	[ "${DB_CLUSTER:-single}" = cluster ] || { echo "set DB_CLUSTER=cluster first (db-cluster.sh init)"; exit 1; }
	replace=no; [ "${2:-}" = --replace ] && replace=yes
	docker compose ps --status running --format '{{.Service}}' dbproxy 2>/dev/null | grep -q dbproxy \
		|| { echo "dbproxy is not running here: docker compose up -d dbnode dbproxy"; exit 1; }
	for s in services services2; do docker compose stop "$s" >/dev/null 2>&1 || true; done
	docker compose stop db >/dev/null 2>&1 || true
	# the single database, started once without its ports (the node may use them)
	old=$(docker compose --profile db run -d --rm --no-deps -e DB_CLUSTER=single db) || { echo "could not start the single database (db)"; exit 1; }
	trap 'docker stop "$old" >/dev/null 2>&1' EXIT
	for i in $(seq 1 90); do docker logs "$old" 2>&1 | grep -q "^db: $ENGINE ready" && break; sleep 1; done
	echo "services stopped here (stop services2 on other machines too while this runs)"
	if [ "$ENGINE" = pgsql ]; then
		q() { docker exec -i -e PGPASSWORD="$DB_PASSWORD" "$old" psql -h dbproxy -U "$DB_USER" -d "$DB_NAME" -tAq -v ON_ERROR_STOP=1 "$@"; }
		tables=$(q -c "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'") || { echo "cannot reach the cluster through dbproxy"; exit 1; }
		if [ "$tables" != 0 ]; then
			[ "$replace" = yes ] || { echo "The cluster already has $tables tables: add --replace to overwrite them with the single database"; exit 1; }
			q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
		fi
		docker exec "$old" setpriv --reuid=postgres --regid=postgres --init-groups \
			pg_dump -h /run/postgresql -d "$DB_NAME" --no-owner --no-acl \
			| q >/dev/null
		n=$(q -c "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")
	else
		q() { docker exec -i -e MYSQL_PWD="$DB_PASSWORD" "$old" mariadb -h dbproxy -u "$DB_USER" "$DB_NAME" -N -B "$@"; }
		tables=$(q -e "SELECT count(*) FROM information_schema.tables WHERE table_schema = DATABASE()") || { echo "cannot reach the cluster through dbproxy"; exit 1; }
		if [ "$tables" != 0 ] && [ "$replace" = no ]; then echo "The cluster already has $tables tables: add --replace to overwrite them"; exit 1; fi
		docker exec "$old" mariadb-dump --protocol=socket --add-drop-table "$DB_NAME" | q
		n=$(q -e "SELECT count(*) FROM information_schema.tables WHERE table_schema = DATABASE()")
	fi
	echo "Copied the single database into the cluster ($n tables). The single database is stopped; its data stays in"
	echo "the services-db volume. Start services: docker compose up -d"
	echo "(this machine runs no single database any more: scripts/compose-servers.sh --no-db)" ;;
add)
	[ $# -ge 3 ] || { echo "usage: db-cluster.sh add NODE ADDRESS"; exit 1; }
	new=$2; addr=$3
	echo "$new" | grep -Eq '^[a-z][a-z0-9-]*$' || { echo "a node name is lower case letters, digits and -"; exit 1; }
	ENVF="${GALAXYNET_ENV:-./.env}"
	case ",$DB_NODES," in
		*",$new,"*) echo "$new is in DB_NODES already" ;;
		*) sed -i "s|^DB_NODES=.*|DB_NODES=$DB_NODES,$new|" "$ENVF"; DB_NODES="$DB_NODES,$new"; echo "DB_NODES=$DB_NODES (in $ENVF)" ;;
	esac
	key="DB_NODE_$(up_ "$new")_ADDRESS"
	if grep -q "^$key=" "$ENVF"; then sed -i "s|^$key=.*|$key=$addr|" "$ENVF"
	else sed -i "/^DB_NODES=/a $key=$addr" "$ENVF"; fi
	# the cluster state moves from the remembered node(s) to the default (all, with 3+)
	[ -f "$LOCAL" ] && sed -i '/^DB_ETCD_NODES=/d' "$LOCAL"
	if [ "${DB_NODE_HERE:-no}" = yes ] && nodes_here | grep -qx dbnode; then
		docker compose up -d --force-recreate --no-deps dbnode >/dev/null
		docker compose ps --status running --format '{{.Service}}' dbproxy 2>/dev/null | grep -q dbproxy && docker compose up -d --force-recreate --no-deps dbproxy >/dev/null
		echo "$DB_NODE_ID restarted with the new node list"
	fi
	echo "Next: the same .env on every machine (commit it), this command on each machine that has a node,"
	echo "then on the new machine: scripts/compose-servers.sh --db-node $new && docker compose up -d"
	echo "With 3 nodes, DB_SYNC=yes is safe again (a commit waits for one of two copies)." ;;
bootstrap)
	need_engine
	[ "$ENGINE" = mysql ] || { echo "Patroni starts the PostgreSQL cluster by itself once two nodes are up"; exit 1; }
	[ -n "${2:-}" ] || { echo "usage: db-cluster.sh bootstrap <node>   (the node with the newest data: see docs/MAINTENANCE.md)"; exit 1; }
	svc=$2; nodes_here | grep -qx "$svc" || svc=dbnode
	docker compose exec -T "$svc" sh -c 'f=/var/lib/galaxynet-db/mysql-cluster/grastate.dat; sed -i "s/^safe_to_bootstrap:.*/safe_to_bootstrap: 1/" "$f"; grep -E "seqno|safe" "$f"'
	echo "$2 starts the cluster now; the other nodes join it" ;;
*)
	sed -n '2,13p' "$0"; exit 1 ;;
esac
