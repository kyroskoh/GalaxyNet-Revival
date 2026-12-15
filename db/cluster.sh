#!/bin/bash
# cluster.sh - one node of the services' database cluster (DB_CLUSTER=cluster):
#   pgsql: PostgreSQL run by Patroni, which elects the primary through etcd;
#          the other nodes stream from it and one is promoted when it dies.
#   mysql: MariaDB Galera: every node takes writes, each confirmed on all.
#
#   DB_NODE_ID     this node: one of DB_NODES (db1,db2,db3)
#   DB_NODES       every node; DB_NODE_<ID>_ADDRESS where the others reach it
#   DB_WITNESS     pgsql: a third machine that only votes (an etcd member, no
#                  database): with it, two nodes fail over by themselves
#   DB_ETCD_NODES  pgsql: the nodes that run an etcd member (default: every node
#                  and the witness when there are 3 or more of them, else the
#                  first node only: two members can never outvote each other, so
#                  with two nodes the first one holds the cluster's state and
#                  the second is a copy, promoted with db-cluster.sh takeover)
#   DB_CLUSTER_NAME, DB_SYNC (pgsql: a commit waits for a standby)
#   secrets: DB_PASSWORD (services' user), DB_ADMIN_PASSWORD, DB_REPLICATION_PASSWORD
# Started by entrypoint.sh when DB_NODE_ID is set. Health on port 8008 (pgsql,
# Patroni's API) or 9200 (mysql): what dbproxy checks to find the right node.
set -eu
: "${DB_NODE_ID:?}" "${DB_NAME:=anope}" "${DB_USER:=anope}"
NODES=$(echo "${DB_NODES:-db1,db2,db3}" | tr ',' ' ')
WITNESS=${DB_WITNESS:-}
# the witness votes only: no database, so it needs none of the passwords
if [ -n "$WITNESS" ] && [ "$DB_NODE_ID" = "$WITNESS" ]; then
	[ "$DB_ENGINE" = pgsql ] || { echo "db: DB_WITNESS is for SERVICES_DB=pgsql" >&2; exit 1; }
	ROLE=witness
else
	ROLE=node
	: "${DB_PASSWORD:?DB_PASSWORD is not set (secrets/galaxynet.env)}"
	: "${DB_ADMIN_PASSWORD:?DB_ADMIN_PASSWORD is not set: run ./scripts/db-cluster.sh init}"
	: "${DB_REPLICATION_PASSWORD:?DB_REPLICATION_PASSWORD is not set: run ./scripts/db-cluster.sh init}"
fi
NAME=${DB_CLUSTER_NAME:-galaxynet}
up() { echo "$1" | tr 'a-z.-' 'A-Z__'; }
addr() { eval "a=\${DB_NODE_$(up "$1")_ADDRESS:-}"; echo "${a:-$1}"; }   # default: the node's name (one machine)
ME=$(addr "$DB_NODE_ID")
case " $NODES $WITNESS " in *" $DB_NODE_ID "*) ;; *) echo "db: DB_NODE_ID $DB_NODE_ID is not in DB_NODES ($NODES) nor DB_WITNESS" >&2; exit 1 ;; esac
case "$DB_NAME$DB_USER$NAME" in *[!A-Za-z0-9_-]*) echo "db: DB_NAME, DB_USER and DB_CLUSTER_NAME: letters, digits, - and _" >&2; exit 1 ;; esac
sq() { printf '%s' "$1" | sed "s/'/''/g"; }     # a quoted SQL string
D=/var/lib/galaxynet-db
log() { echo "db[$DB_NODE_ID]: $*"; }

# ------------------------------------------------------------------ pgsql
if [ "$DB_ENGINE" = pgsql ]; then
	BIN=$(ls -d /usr/lib/postgresql/*/bin | tail -1)
	mkdir -p "$D/etcd" "$D/pgsql-cluster" /run/postgresql
	chown -R postgres:postgres "$D" /run/postgresql
	chmod 700 "$D/pgsql-cluster"

	# etcd: the cluster's shared memory of who is primary
	ETCD=$(echo "${DB_ETCD_NODES:-}" | tr ',' ' ')
	if [ -z "$ETCD" ]; then
		voters=$(echo $NODES $WITNESS)
		if [ "$(echo $voters | wc -w)" -ge 3 ]; then ETCD=$voters; else ETCD=$(echo $NODES | awk '{print $1}'); fi
	fi
	case " $ETCD " in *" $DB_NODE_ID "*) ;; *) [ "$ROLE" = witness ] && { log "the witness is not among the etcd nodes ($ETCD): nothing to do"; exit 1; } ;; esac
	hosts=""; for n in $ETCD; do hosts="$hosts${hosts:+,}$(addr "$n"):2379"; done
	http_get() { # http_get <url>: the body when the answer is 200
		python3 - "$1" <<'PY' 2>/dev/null
import sys, urllib.request
try:
    r = urllib.request.urlopen(urllib.request.Request(sys.argv[1], method="GET"), timeout=3)
    sys.stdout.write(r.read().decode()); sys.exit(0 if r.status == 200 else 1)
except Exception:
    sys.exit(1)
PY
	}

	# The fence: after ./scripts/db-cluster.sh takeover, another node is the
	# primary with a cluster state of its own, which does not know this node.
	# Starting here would make a second primary: wait for rejoin instead.
	if [ "$ROLE" = node ] && [ -s "$D/pgsql-cluster/PG_VERSION" ]; then
		while :; do
			fenced=""
			for n in $NODES; do
				[ "$n" = "$DB_NODE_ID" ] && continue
				http_get "http://$(addr "$n"):8008/primary" >/dev/null || continue
				members=$(http_get "http://$(addr "$n"):8008/cluster" | python3 -c 'import sys, json; print(" ".join(m["name"] for m in json.load(sys.stdin).get("members", [])))' 2>/dev/null || true)
				# a primary that holds the cluster state with us is fine; so is one whose
				# etcd we use (after rejoin, Patroni registers us there in a moment)
				case " $members " in *" $DB_NODE_ID "*) continue ;; esac
				case " $ETCD " in *" $n "*) continue ;; esac
				fenced=$n
			done
			[ -z "$fenced" ] && break
			log "$fenced is the primary of a cluster that does not include this node (a takeover): not starting, so there is never a second primary. To follow it: ./scripts/db-cluster.sh rejoin"
			sleep 30
		done
	fi

	etcd_pid=""
	case " $ETCD " in *" $DB_NODE_ID "*)
		state=existing; initial=""; joined=no
		if [ ! -d "$D/etcd/member" ]; then
			# a cluster may already run on the other etcd nodes: join it
			list=""
			for n in $ETCD; do
				[ "$n" = "$DB_NODE_ID" ] && continue
				list=$(ETCDCTL_API=3 etcdctl --endpoints="http://$(addr "$n"):2379" --dial-timeout=3s member list 2>/dev/null) && [ -n "$list" ] && { ep="http://$(addr "$n"):2379"; break; }
				list=""
			done
			if [ -n "$list" ]; then
				if ! echo "$list" | grep -q "http://$ME:2380"; then
					log "joining the running etcd cluster at $ep"
					out=$(ETCDCTL_API=3 etcdctl --endpoints="$ep" member add "$DB_NODE_ID" --peer-urls="http://$ME:2380") || { log "etcd member add failed: $out"; exit 1; }
					initial=$(echo "$out" | sed -n 's/^ETCD_INITIAL_CLUSTER="\(.*\)"$/\1/p')
					joined=yes
				else
					# added before but never started: rebuild the member list
					initial=$(echo "$list" | awk -F', ' -v me="$DB_NODE_ID" -v url="http://$ME:2380" '{ n = $3; if ($4 == url) n = me; printf "%s%s=%s", (NR > 1 ? "," : ""), n, $4 }')
				fi
			else
				# no cluster answers: a new one, of all the etcd nodes, which start it together
				# (it takes writes once most of them are up, so one node alone cannot start a second one)
				state=new
				for n in $ETCD; do initial="$initial${initial:+,}$n=http://$(addr "$n"):2380"; done
			fi
		fi
		setpriv --reuid=postgres --regid=postgres --init-groups etcd --name "$DB_NODE_ID" --data-dir "$D/etcd" \
			--listen-peer-urls http://0.0.0.0:2380 --listen-client-urls http://0.0.0.0:2379 \
			--advertise-client-urls "http://$ME:2379" --initial-advertise-peer-urls "http://$ME:2380" \
			${initial:+--initial-cluster "$initial"} --initial-cluster-state "$state" --initial-cluster-token "$NAME" \
			--log-level warn &
		etcd_pid=$!
		if [ "$joined" = yes ]; then
			# a new member must come up, or the others lose their majority: undo it if not
			for i in $(seq 1 60); do ETCDCTL_API=3 etcdctl --endpoints="http://127.0.0.1:2379" endpoint health >/dev/null 2>&1 && break; sleep 1; done
			if ! ETCDCTL_API=3 etcdctl --endpoints="http://127.0.0.1:2379" endpoint health >/dev/null 2>&1; then
				id=$(ETCDCTL_API=3 etcdctl --endpoints="$ep" member list | awk -F', ' -v url="http://$ME:2380" '$4 == url {print $1}')
				[ -n "$id" ] && ETCDCTL_API=3 etcdctl --endpoints="$ep" member remove "$id" >/dev/null
				log "etcd did not come up here: removed this member again"; exit 1
			fi
			log "joined etcd"
		fi ;;
	esac

	if [ "$ROLE" = witness ]; then
		log "witness at $ME: votes in the cluster state (etcd on: $ETCD), holds no database"
		trap 'kill -TERM "$etcd_pid"; wait "$etcd_pid"; exit 0' TERM INT
		wait "$etcd_pid"
		exit 1
	fi

	# runs once, on the node that creates the cluster: the services' user and database
	cat > /run/postgresql/post-bootstrap.sh <<EOF
#!/bin/sh
set -e
psql "\$1" -q -v ON_ERROR_STOP=1 -c "CREATE ROLE \"$DB_USER\" LOGIN PASSWORD '$(sq "$DB_PASSWORD")'" \
	-c "CREATE DATABASE \"$DB_NAME\" OWNER \"$DB_USER\" ENCODING 'UTF8'"
EOF
	chmod 700 /run/postgresql/post-bootstrap.sh
	sync_mode=false; [ "${DB_SYNC:-yes}" = yes ] && sync_mode=true
	cat > /run/postgresql/patroni.yml <<EOF
scope: $NAME
name: $DB_NODE_ID
restapi:
  listen: 0.0.0.0:8008
  connect_address: $ME:8008
etcd3:
  hosts: $hosts
bootstrap:
  dcs:
    ttl: 15
    loop_wait: 3
    retry_timeout: 5
    maximum_lag_on_failover: 1048576
    synchronous_mode: $sync_mode
    postgresql:
      use_pg_rewind: true
      parameters:
        wal_level: replica
        hot_standby: "on"
        wal_log_hints: "on"
        max_wal_senders: 10
        max_replication_slots: 10
  initdb:
  - encoding: UTF8
  - data-checksums
  post_bootstrap: /run/postgresql/post-bootstrap.sh
postgresql:
  listen: 0.0.0.0:5432
  connect_address: $ME:5432
  data_dir: $D/pgsql-cluster
  bin_dir: $BIN
  pgpass: /run/postgresql/pgpass
  basebackup:
  - checkpoint: fast
  pg_hba:
  - local all all peer
  - host replication replicator 0.0.0.0/0 scram-sha-256
  - host replication replicator ::/0 scram-sha-256
  - host all all 0.0.0.0/0 scram-sha-256
  - host all all ::/0 scram-sha-256
  authentication:
    superuser:
      username: postgres
      password: '$(sq "$DB_ADMIN_PASSWORD")'
    replication:
      username: replicator
      password: '$(sq "$DB_REPLICATION_PASSWORD")'
    rewind:
      username: postgres
      password: '$(sq "$DB_ADMIN_PASSWORD")'
  parameters:
    unix_socket_directories: /run/postgresql
EOF
	chown postgres:postgres /run/postgresql/patroni.yml /run/postgresql/post-bootstrap.sh
	chmod 600 /run/postgresql/patroni.yml
	log "pgsql node at $ME, cluster $NAME (${NODES}), etcd on: $ETCD, synchronous: $sync_mode"
	setpriv --reuid=postgres --regid=postgres --init-groups patroni /run/postgresql/patroni.yml &
	pid=$!
	trap 'kill -TERM "$pid"; wait "$pid"; [ -n "$etcd_pid" ] && { kill -TERM "$etcd_pid"; wait "$etcd_pid"; }; exit 0' TERM INT
	wait "$pid"
	[ -n "$etcd_pid" ] && kill -TERM "$etcd_pid" 2>/dev/null
	exit 1
fi

# ------------------------------------------------------------------ mysql (Galera)
[ "$DB_ENGINE" = mysql ] || { echo "db: DB_ENGINE must be mysql or pgsql" >&2; exit 1; }
DD=$D/mysql-cluster
peers=""; for n in $NODES; do peers="$peers${peers:+,}$(addr "$n")"; done
cat > /etc/mysql/mariadb.conf.d/99-galaxynet-galera.cnf <<EOF
[mysqld]
datadir = $DD
bind-address = 0.0.0.0
skip-name-resolve
binlog_format = ROW
default_storage_engine = InnoDB
innodb_autoinc_lock_mode = 2
wsrep_on = ON
wsrep_provider = /usr/lib/galera/libgalera_smm.so
wsrep_cluster_name = $NAME
wsrep_cluster_address = gcomm://$peers
wsrep_node_name = $DB_NODE_ID
wsrep_node_address = $ME
wsrep_sst_method = rsync
EOF
mkdir -p "$DD" /run/mysqld
chown -R mysql:mysql "$D" /run/mysqld
if [ ! -d "$DD/mysql" ]; then
	log "creating the MariaDB files"
	mariadb-install-db --user=mysql --datadir="$DD" --skip-test-db >/dev/null
fi

# Start a new cluster, or join one? Join if any other node answers. Otherwise
# only a node whose data is safe to start from (it stopped last, cleanly) starts
# the cluster; the first node does on a brand-new cluster. Others wait.
peer_up() {
	for n in $NODES; do
		[ "$n" = "$DB_NODE_ID" ] && continue
		(exec 3<>"/dev/tcp/$(addr "$n")/4567") 2>/dev/null && return 0
	done 2>/dev/null; return 1
}
first=$(echo "$NODES" | awk '{print $1}')
safe=$(sed -n 's/^safe_to_bootstrap: *//p' "$DD/grastate.dat" 2>/dev/null || echo 0)
seqno=$(sed -n 's/^seqno: *//p' "$DD/grastate.dat" 2>/dev/null || echo -1)
new_cluster=""
waited=0
until peer_up; do
	# re-read: ./scripts/db-cluster.sh bootstrap marks this node safe while it waits
	safe=$(sed -n 's/^safe_to_bootstrap: *//p' "$DD/grastate.dat" 2>/dev/null || echo 0)
	if [ "$safe" = 1 ] || { [ "$DB_NODE_ID" = "$first" ] && [ "$seqno" = -1 ] && [ ! -f "$D/.galera-joined" ]; }; then
		new_cluster=--wsrep-new-cluster; break
	fi
	[ $((waited % 30)) = 0 ] && log "no other node answers yet; waiting (to start the cluster from this node: ./scripts/db-cluster.sh bootstrap $DB_NODE_ID)"
	sleep 2; waited=$((waited + 2))
done
log "mysql node at $ME, cluster $NAME: $([ -n "$new_cluster" ] && echo "starting a new cluster" || echo "joining $peers")"
mariadbd --user=mysql $new_cluster &
pid=$!
trap 'kill -TERM "$pid"; wait "$pid"; exit 0' TERM INT

# synced: the services' database and user (replicated to every node)
for i in $(seq 1 300); do
	state=$(mariadb --protocol=socket -N -B -e "SHOW STATUS LIKE 'wsrep_local_state'" 2>/dev/null | awk '{print $2}')
	[ "$state" = 4 ] && break
	kill -0 "$pid" 2>/dev/null || exit 1
	sleep 1
done
touch "$D/.galera-joined"
mariadb --protocol=socket <<SQL
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS '$DB_USER'@'%' IDENTIFIED BY '$(sq "$DB_PASSWORD")';
ALTER USER '$DB_USER'@'%' IDENTIFIED BY '$(sq "$DB_PASSWORD")';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'%';
CREATE USER IF NOT EXISTS 'galaxynet_admin'@'%' IDENTIFIED BY '$(sq "$DB_ADMIN_PASSWORD")';
ALTER USER 'galaxynet_admin'@'%' IDENTIFIED BY '$(sq "$DB_ADMIN_PASSWORD")';
GRANT ALL PRIVILEGES ON *.* TO 'galaxynet_admin'@'%' WITH GRANT OPTION;
FLUSH PRIVILEGES;
SQL
log "synced"
# health for dbproxy: 200 when this node is synced with the cluster
python3 /usr/local/bin/galaxynet-db-health &
wait "$pid"
