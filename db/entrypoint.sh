#!/bin/sh
# Starts the database (DB_ENGINE: mysql = MariaDB, pgsql = PostgreSQL) and makes
# sure the services database and its user exist.
# DB_NAME, DB_USER (.env) and DB_PASSWORD (secrets/galaxynet.env).
set -eu
# a node of a cluster (DB_CLUSTER=cluster, DB_NODE_ID): see cluster.sh
if [ "${DB_CLUSTER:-single}" = cluster ] && [ -n "${DB_NODE_ID:-}" ]; then
	exec /usr/local/bin/galaxynet-db-cluster
fi
: "${DB_NAME:=anope}" "${DB_USER:=anope}"
: "${DB_PASSWORD:?DB_PASSWORD is not set: add it to secrets/galaxynet.env (see README, Services failover)}"
# names are checked so they can be quoted safely below
case "$DB_NAME$DB_USER" in *[!A-Za-z0-9_]*) echo "db: DB_NAME and DB_USER may use letters, digits and _ only" >&2; exit 1 ;; esac
pw=$(printf '%s' "$DB_PASSWORD" | sed "s/'/''/g")    # a quoted SQL string, for both engines
D=/var/lib/galaxynet-db/$DB_ENGINE                    # one folder per engine, so switching is safe

case "$DB_ENGINE" in
mysql)
	if [ ! -d "$D/mysql" ]; then
		echo "db: creating the MariaDB files"
		mkdir -p "$D"; chown mysql:mysql "$D"
		mariadb-install-db --user=mysql --datadir="$D" --skip-test-db >/dev/null
	fi
	chown -R mysql:mysql "$D" /run/mysqld
	mariadbd --user=mysql --datadir="$D" --bind-address=0.0.0.0 --skip-name-resolve &
	pid=$!
	trap 'kill -TERM "$pid"; wait "$pid"; exit 0' TERM INT
	for i in $(seq 1 60); do mariadb-admin --protocol=socket ping >/dev/null 2>&1 && break; sleep 1; done
	mariadb --protocol=socket <<SQL
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS '$DB_USER'@'%' IDENTIFIED BY '$pw';
ALTER USER '$DB_USER'@'%' IDENTIFIED BY '$pw';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'%';
FLUSH PRIVILEGES;
SQL
	;;
pgsql)
	BIN=$(ls -d /usr/lib/postgresql/*/bin | tail -1)
	if [ ! -s "$D/PG_VERSION" ]; then
		echo "db: creating the PostgreSQL files"
		mkdir -p "$D"; chown postgres:postgres "$D"; chmod 700 "$D"
		setpriv --reuid=postgres --regid=postgres --init-groups "$BIN/initdb" -D "$D" -E UTF8 --auth-local=peer --auth-host=scram-sha-256 >/dev/null
		echo "host all all 0.0.0.0/0 scram-sha-256" >> "$D/pg_hba.conf"
		echo "host all all ::/0 scram-sha-256" >> "$D/pg_hba.conf"
	fi
	chown -R postgres:postgres "$D" /run/postgresql
	setpriv --reuid=postgres --regid=postgres --init-groups "$BIN/postgres" -D "$D" -c listen_addresses='*' -c unix_socket_directories=/run/postgresql &
	pid=$!
	trap 'kill -INT "$pid"; wait "$pid"; exit 0' TERM INT
	for i in $(seq 1 60); do setpriv --reuid=postgres --regid=postgres --init-groups "$BIN/pg_isready" -q -h /run/postgresql && break; sleep 1; done
	psql_() { setpriv --reuid=postgres --regid=postgres --init-groups psql -h /run/postgresql -q -v ON_ERROR_STOP=1 "$@"; }
	psql_ -c "DO \$\$ BEGIN
		IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$DB_USER') THEN CREATE ROLE \"$DB_USER\" LOGIN; END IF;
		END \$\$;" -c "ALTER ROLE \"$DB_USER\" WITH LOGIN PASSWORD '$pw'"
	psql_ -tA -c "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME'" | grep -q 1 \
		|| psql_ -c "CREATE DATABASE \"$DB_NAME\" OWNER \"$DB_USER\" ENCODING 'UTF8'"
	;;
*) echo "db: DB_ENGINE must be mysql or pgsql" >&2; exit 1 ;;
esac
echo "db: $DB_ENGINE ready ($DB_NAME, user $DB_USER)"
wait "$pid"
