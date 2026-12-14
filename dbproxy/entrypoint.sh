#!/bin/sh
# Writes the HAProxy config for the database cluster from .env and runs it.
#   SERVICES_DB    mysql or pgsql
#   DB_NODES       db1,db2,db3, with DB_NODE_<ID>_ADDRESS (default: the name)
# PostgreSQL: Patroni's API on each node says which one is the primary
# (GET /primary on 8008): only that one gets connections.
# MariaDB Galera: the health check on 9200 says which nodes are synced; all
# connections go to the first synced one, so writes never conflict.
# Stats: http://<dbproxy>:8404/ (DBPROXY_STATS in .env to publish it).
set -eu
ENGINE=${SERVICES_DB:-mysql}
NODES=$(echo "${DB_NODES:-db1,db2,db3}" | tr ',' ' ')
up() { echo "$1" | tr 'a-z.-' 'A-Z__'; }
addr() {   # this machine's own node (DB_NODE_HERE=yes and DB_NODE_ID, from .env.local) is reached inside Docker
	if [ "${DB_NODE_HERE:-no}" = yes ] && [ "$1" = "${DB_NODE_ID:-}" ]; then echo dbnode; return; fi
	eval "a=\${DB_NODE_$(up "$1")_ADDRESS:-}"; echo "${a:-$1}"; }
case "$ENGINE" in
	pgsql) port=5432; check="option httpchk OPTIONS /primary"; cport=8008 ;;
	mysql) port=3306; check="option httpchk GET /"; cport=9200 ;;
	*) echo "dbproxy: SERVICES_DB must be mysql or pgsql" >&2; exit 1 ;;
esac
C=/etc/haproxy/haproxy.cfg
{
	cat <<CFG
global
	maxconn 2000
	log stdout format raw local0 info

defaults
	mode tcp
	log global
	option tcplog
	timeout connect 3s
	timeout client 8h
	timeout server 8h
	timeout check 2s

frontend stats
	mode http
	bind :8404
	stats enable
	stats uri /
	stats refresh 5s

listen database
	bind :$port
	$check
	http-check expect status 200
	default-server inter 2s fall 2 rise 2 resolvers docker init-addr last,libc,none on-marked-down shutdown-sessions
CFG
	first=yes
	for n in $NODES; do
		backup=""
		# Galera: one node takes everything, the others wait as backups
		[ "$ENGINE" = mysql ] && [ "$first" = no ] && backup=" backup"
		echo "	server $n $(addr "$n"):$port check port $cport$backup"
		first=no
	done
	cat <<CFG

resolvers docker
	parse-resolv-conf
	hold valid 10s
CFG
} > "$C"
echo "dbproxy: $ENGINE on port $port -> $(for n in $NODES; do printf '%s ' "$(addr "$n")"; done)"
exec haproxy -W -db -f "$C"
