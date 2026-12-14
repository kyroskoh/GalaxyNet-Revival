#!/bin/sh
# db-cluster.sh - the services' database as a cluster (DB_CLUSTER=cluster):
# PostgreSQL with Patroni and etcd (SERVICES_DB=pgsql), or MariaDB Galera (mysql).
#
#   ./scripts/db-cluster.sh init           passwords, DB_CLUSTER=cluster, next steps
#   ./scripts/db-cluster.sh up             all three nodes and dbproxy on this machine
#   ./scripts/db-cluster.sh node           this machine's node (DB_NODE_ID) only
#   ./scripts/db-cluster.sh status         the nodes, who takes writes, dbproxy's view
#   ./scripts/db-cluster.sh switchover N   pgsql: make node N the primary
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
any_node() { n=$(nodes_here | head -1); [ -n "$n" ] || { echo "no database node runs on this machine"; exit 1; }; echo "$n"; }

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
                                one: DB_NODE_ID=<its id> and DB_NODE_BIND=<its address> in
                                $ENVF and ./scripts/db-cluster.sh node; on the services
                                machines COMPOSE_PROFILES=failover,dbproxy.
Then: docker compose up -d, and ./scripts/db-cluster.sh status.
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
			patronictl -c /run/postgresql/patroni.yml list 2>/dev/null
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
	docker compose exec -T "$n" setpriv --reuid=postgres --regid=postgres --init-groups \
		patronictl -c /run/postgresql/patroni.yml switchover --candidate "$2" --force ;;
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
