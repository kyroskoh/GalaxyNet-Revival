#!/bin/sh
# compose-servers.sh - what runs on this machine: a container for each server in
# HUBS / LEAVES that lives here, and which of services, services2 and the
# database run here.
#
#   scripts/compose-servers.sh [--services services|services2|both|none] [--db|--no-db]
#                              [--db-node <node> [--db-bind <address>] | --no-db-node] [id ...]
#
# Writes two files that stay on this machine (never committed):
#   docker-compose.override.yml   the containers (Docker Compose reads it by itself)
#   .env.local                    LOCAL_SERVERS, SERVICES_HERE, DB_HERE (and
#                                 DB_HOST=db when the database is here); read after
#                                 .env, so .env can be the same on every machine
# The choices are remembered in .env.local: run it with no options to rebuild the
# containers after changing .env. The first time, the defaults are:
#   servers    the ids given, else every id whose SERVER_<ID>_ADDRESS is unset
#   services   "services" when a hub runs here, else none
#   database   here when services runs here and SERVICES_DB is mysql or pgsql
#              (one database: --db). With DB_CLUSTER=cluster, --db-node <node>
#              runs this machine's node of the cluster (one of DB_NODES), its
#              ports published on --db-bind (default 0.0.0.0: firewall them to
#              the other nodes), and dbproxy runs wherever services do.
#              --db-witness: this machine is DB_WITNESS, which only votes (ports
#              2379 and 2380); it needs no secrets and runs nothing else.
#   webchat    --webchat: the web chat (webchat/) runs here, on WEBCHAT_PUBLISH
#              (443); --no-webchat: not here. Default: not here.
# Servers on this machine reach each other inside Docker; SERVER_<ID>_ADDRESS
# (a public name or IP) is how the OTHER machines reach them.
# Ports, per server: SERVER_<ID>_PORTS in .env ("host:container", comma
# separated). Else a leaf gets 6667 and 6697 (the next leaf here 6668 and 6698,
# ...), and a hub its server ports on 127.0.0.1 only (17000, 17001, ...). A hub
# other machines link to: SERVER_<ID>_PORTS=7000:7000,7001:7001, firewalled.
# Then: docker compose up -d --build --remove-orphans
set -euf
cd "$(dirname "$0")/.."
LOCAL=.env.local
set -a
ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac; [ -f "$ENVFILE" ] && . "$ENVFILE"
[ -f "$LOCAL" ] && . "./$LOCAL"
. ./scripts/network-defaults.sh
. ./scripts/topology.sh
set +a
topo_check || exit 1
# (a witness needs none: it is made below)
case " $* " in *" --db-witness "*) ;; *)
	[ -f secrets/galaxynet.env ] || [ "${DB_NODE_ID:-}" = "${DB_WITNESS:--}" ] || { echo "Run ./setup.sh first (Docker Compose needs secrets/galaxynet.env)"; exit 1; } ;;
esac
OUT=docker-compose.override.yml
MARK="# Written by scripts/compose-servers.sh"
die() { echo "compose-servers.sh: $*" >&2; exit 1; }

svc=""; db=""; ids=""; node=""; bind=""; webchat=""
while [ $# -gt 0 ]; do
	case "$1" in
		--db-node) [ $# -ge 2 ] || die "--db-node needs a node from DB_NODES"; node=$2; shift 2 ;;
		--db-bind) [ $# -ge 2 ] || die "--db-bind needs an address"; bind=$2; shift 2 ;;
		--no-db-node) node=none; shift ;;
		--db-witness) [ -n "${DB_WITNESS:-}" ] || die "--db-witness: set DB_WITNESS (and its DB_NODE_<WITNESS>_ADDRESS) in .env first"
			node=$DB_WITNESS; shift ;;
		--services) [ $# -ge 2 ] || die "--services needs a value"; svc=$2; shift 2 ;;
		--db) db=yes; shift ;;
		--no-db) db=no; shift ;;
		--webchat) webchat=yes; shift ;;
		--no-webchat) webchat=no; shift ;;
		-*) die "unknown option $1" ;;
		*) ids="$ids $1"; shift ;;
	esac
done

# the servers here: given, remembered, or those without an address elsewhere
if [ -n "$ids" ]; then here=$(echo $ids)
elif [ -n "${LOCAL_SERVERS:-}" ]; then here=$(echo "$LOCAL_SERVERS" | tr ',' ' ')
else
	here=""
	for id in $(topo_all); do
		a=$(topo_get "SERVER_$(topo_upper "$id")_ADDRESS")
		if [ -z "$a" ] || [ "$a" = "$id" ]; then here="$here $id"; fi
	done
	here=$(echo $here)
fi
# a machine for a database node only runs no IRC server
dbonly=no
case "$node" in ""|none) [ -z "$node" ] && [ "${DB_NODE_HERE:-no}" = yes ] && dbonly=yes ;; *) dbonly=yes ;; esac
[ -n "$here" ] || [ "$dbonly" = yes ] || die "which servers run on this machine? Every server has an address elsewhere: name them, e.g.
  scripts/compose-servers.sh --services services --db $(topo_hubs | awk '{print $1}') $(topo_leaves | awk '{print $1}')"
for id in $here; do [ "$(topo_role "$id")" != none ] || die "$id is not in HUBS or LEAVES"; done
case "$(echo "$here" | tr -d 'a-z0-9 -')" in "") ;; *) die "server ids may use a-z, 0-9 and '-' only" ;; esac
hubs_here=""; for id in $here; do [ "$(topo_role "$id")" = hub ] && hubs_here="$hubs_here $id"; done
first_hub=$(echo $hubs_here | awk '{print $1}')

# services and the database here
[ -n "$svc" ] || svc=${SERVICES_HERE:-}
if [ -z "$svc" ]; then svc=none; [ -n "$first_hub" ] && svc=services; fi
case "$svc" in services|services2|both|none) ;; *) die "--services must be services, services2, both or none" ;; esac
runs() { [ "$svc" = both ] || [ "$svc" = "$1" ]; }
[ -n "$db" ] || db=${DB_HERE:-}
if [ -z "$db" ]; then
	db=no
	case "${SERVICES_DB:-flatfile}" in mysql|pgsql) if runs services && [ "${DB_CLUSTER:-single}" = single ]; then db=yes; fi ;; esac
fi
# this machine's node of a database cluster
if [ -z "$node" ]; then [ "${DB_NODE_HERE:-no}" = yes ] && node=${DB_NODE_ID:-} || node=none; fi
if [ "$node" != none ]; then
	[ "${DB_CLUSTER:-single}" = cluster ] || die "--db-node: set DB_CLUSTER=cluster (scripts/db-cluster.sh init) first"
	case ",${DB_NODES:-db1,db2,db3},${DB_WITNESS:-}," in *",$node,"*) ;; *) die "--db-node $node is not in DB_NODES (${DB_NODES:-db1,db2,db3}) nor DB_WITNESS" ;; esac
	if [ "$node" = "${DB_WITNESS:-}" ]; then
		[ "${SERVICES_DB:-}" = pgsql ] || die "a witness is for SERVICES_DB=pgsql"
		# it needs no secrets; Compose only wants the file to exist
		[ -f secrets/galaxynet.env ] || { mkdir -p secrets && chmod 700 secrets && echo "# the witness needs no secrets" > secrets/galaxynet.env && chmod 600 secrets/galaxynet.env; }
	fi
	[ -n "$bind" ] || bind=${DB_NODE_BIND_HERE:-0.0.0.0}
	[ "$db" = yes ] && die "--db (one database) and --db-node (a cluster) don't go together"
	db=no
fi
if [ "$db" = yes ]; then
	case "${SERVICES_DB:-flatfile}" in mysql|pgsql) ;; *) die "--db: set SERVICES_DB=pgsql (or mysql) in .env first" ;; esac
	[ "${DB_CLUSTER:-single}" = single ] || die "--db is the single database; a cluster node is scripts/db-cluster.sh node"
fi

if [ -f "$OUT" ] && ! head -n 1 "$OUT" | grep -qF "$MARK"; then die "$OUT exists and was not written by this script: move it away first"; fi

# .env.local: this machine's choices (other lines in it are kept)
[ -f "$LOCAL" ] || printf '%s\n%s\n' "# This machine only (never committed): written by scripts/compose-servers.sh," \
	"# read after .env. Lines you add yourself are kept." > "$LOCAL"
setlocal() {
	tmp=$(mktemp "$LOCAL.XXXXXX")
	awk -v k="$1" -v line="$1=$2" 'BEGIN { d = 0 } index($0, k "=") == 1 { if (!d) print line; d = 1; next } { print } END { if (!d) print line }' "$LOCAL" > "$tmp"
	mv "$tmp" "$LOCAL"
}
dellocal() { tmp=$(mktemp "$LOCAL.XXXXXX"); grep -v "^$1=" "$LOCAL" > "$tmp" || true; mv "$tmp" "$LOCAL"; }
[ -n "$webchat" ] || webchat=${WEBCHAT_HERE:-no}
if [ "$webchat" = yes ] && ! grep -q '^WEBCHAT_WEBIRC_PASSWORD=.' secrets/galaxynet.env 2>/dev/null; then
	# the gateway and the leaves share it: copy secrets/ to the other machines afterwards
	printf '\n# the web chat passes on its users'"'"' own addresses with it (WEBIRC)\nWEBCHAT_WEBIRC_PASSWORD=%s\n' \
		"$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 32)" >> secrets/galaxynet.env
	echo "Made WEBCHAT_WEBIRC_PASSWORD in secrets/galaxynet.env: copy secrets/ to the other machines (scripts/sync-secrets.sh)."
fi
setlocal LOCAL_SERVERS "\"$here\""
setlocal SERVICES_HERE "$svc"
setlocal DB_HERE "$db"
setlocal WEBCHAT_HERE "$webchat"
if [ "$db" = yes ]; then setlocal DB_HOST db; elif grep -q '^DB_HOST=db$' "$LOCAL"; then dellocal DB_HOST; fi
if [ "$node" != none ]; then
	setlocal DB_NODE_HERE yes; setlocal DB_NODE_ID "$node"; setlocal DB_NODE_BIND "$bind"; setlocal DB_NODE_BIND_HERE "$bind"
else
	setlocal DB_NODE_HERE no; for k in DB_NODE_ID DB_NODE_BIND DB_NODE_BIND_HERE; do dellocal "$k"; done
fi
chmod 644 "$LOCAL"

ports_of() { # ports_of <id> <leaf index> <hub index>: comma separated
	u=$(topo_upper "$1"); p=$(topo_get "SERVER_${u}_PORTS")
	if [ -z "$p" ] && [ "$1" = hub ]; then        # the settings of the former built-in hub
		p="${HUB_SERVER_PORT:-127.0.0.1:17000}:7000,${HUB_SERVICES_PORT:-127.0.0.1:17001}:7001"
	fi
	n=${1#sg}
	if [ -z "$p" ] && [ "$n" != "$1" ] && [ -n "$n" ] && [ -z "$(echo "$n" | tr -d 0-9)" ]; then   # sg<n>, as before
		p="$(topo_get "LEAF${n}_PORT"):6667,$(topo_get "LEAF${n}_TLS_PORT"):6697,$(topo_get "LEAF${n}_SERVER_PORT"):7000"
		case "$p" in :*|*,:*) p="" ;; esac
	fi
	if [ -z "$p" ]; then
		if [ "$(topo_role "$1")" = leaf ]; then p="$((6667 + $2)):6667,$((6697 + $2)):6697,127.0.0.1:$((17011 + $2)):7000"
		else p="127.0.0.1:$((17000 + 2 * $3)):7000,127.0.0.1:$((17001 + 2 * $3)):7001"; fi
	fi
	printf '%s' "$p"
}
yaml_list() { printf '%s' "$1" | tr ',' '\n' | sed 's/^ *//; s/ *$//' | grep -v '^$' | sed 's/.*/"&"/' | paste -sd, - | sed 's/^/[/; s/$/]/'; }
ENVF='["${GALAXYNET_ENV:-./.env}", ./secrets/galaxynet.env, { path: ./.env.local, required: false }]'

{
	echo "$MARK for: $here (services: $svc, database: $db, cluster node: $node)"
	echo "# Do not edit: change .env (or the options) and run scripts/compose-servers.sh again."
	echo "services:"
	li=0; hi=0
	# one server builds the image and the others use it: two builds of the same
	# image at once fail ("failed to execute bake")
	build="    build: ./unrealircd"
	for id in $here; do
		role=$(topo_role "$id")
		ports=$(yaml_list "$(ports_of "$id" "$li" "$hi")")
		if [ "$role" = leaf ]; then li=$((li + 1)); else hi=$((hi + 1)); fi
		cat <<EOF
  $id:                         # $role: $(topo_name "$id")
    image: galaxynet/unrealircd
$build
    restart: unless-stopped
    hostname: $id
    env_file: $ENVF
    environment: { SERVER_ID: $id, GALAXYNET_ENV_PATH: "\${GALAXYNET_ENV:-.env}" }
    networks: [galaxynet]
EOF
		if [ "$role" = leaf ] && [ -n "$first_hub" ]; then echo "    depends_on: [$first_hub]"; fi
		cat <<EOF
    volumes:
      - ./unrealircd/conf:/galaxynet/conf:ro
      - ./scripts:/galaxynet/scripts:ro
      - ./secrets:/galaxynet/secrets:ro
      - .:/galaxynet/project:ro
      - $id-data:/opt/unrealircd/data
    ports: $ports
EOF
		build="    pull_policy: never            # the image is built by the first server here"
	done
	for s in services services2; do
		if runs "$s"; then
			echo "  $s:"
			if [ "$s" = services2 ]; then echo "    profiles: !reset []          # runs here"; fi
			echo "    env_file: !override $ENVF"
			if [ -n "$first_hub" ]; then echo "    depends_on: [$first_hub]"; fi
		elif [ "$s" = services ]; then
			echo "  services:"
			echo "    profiles: [not-here]"
		else
			echo "  services2:                   # only with --profile failover (tests)"
			echo "    env_file: !override $ENVF"
		fi
	done
	if [ "$node" != none ]; then
		echo "  dbnode:                      # this machine's node of the database cluster: $node"
		echo "    profiles: !reset []"
		echo "    env_file: !override $ENVF"
		echo "    environment: { DB_NODE_ID: $node }"
		if [ "$node" = "${DB_WITNESS:-}" ]; then dbports="2379 2380"     # the witness: etcd only
		elif [ "${SERVICES_DB:-mysql}" = pgsql ]; then dbports="5432 8008 2379 2380"; else dbports="3306 4444 4567 4568 9200"; fi
		echo "    ports: !override [$(for p in $dbports; do printf '"%s:%s:%s",' "$bind" "$p" "$p"; done | sed 's/,$//')]"
	fi
	if [ "${DB_CLUSTER:-single}" = cluster ] && [ "$svc" != none ]; then
		echo "  dbproxy:                     # services reach the cluster's primary through it"
		echo "    profiles: !reset []"
		echo "    env_file: !override $ENVF"
	fi
	if [ "$db" = yes ]; then
		echo "  db:"
		echo "    profiles: !reset []          # the services' database runs here"
		echo "    env_file: !override $ENVF"
	fi
	if [ "$webchat" = yes ]; then
		echo "  webchat:                     # the web chat runs here"
		echo "    profiles: !reset []"
		echo "    env_file: !override $ENVF"
	fi
	echo "volumes:"
	for id in $here; do echo "  $id-data:"; done
} > "$OUT.new"
mv "$OUT.new" "$OUT"
if ! docker compose config --quiet 2>"$OUT.err"; then
	echo "Docker Compose does not accept $OUT:"; tail -n 5 "$OUT.err"; rm -f "$OUT.err"; exit 1
fi
rm -f "$OUT.err"
echo "This machine: $here; services: $svc; database: $([ "$node" != none ] && echo "cluster node $node on $bind" || echo "$db"); web chat: $webchat (saved in $LOCAL)"
[ "$node" != none ] && [ "$bind" = 0.0.0.0 ] && echo "  The node's ports (5432, 8008, 2379, 2380) are open on every address: firewall them to the other nodes and the services machines."
li=0; hi=0
for id in $here; do
	role=$(topo_role "$id")
	echo "  $id  $role  $(topo_name "$id")  ports $(ports_of "$id" "$li" "$hi")"
	if [ "$role" = leaf ]; then li=$((li + 1)); else hi=$((hi + 1)); fi
done
echo "Containers: $(docker compose config --services 2>/dev/null | paste -sd' ' -)"
echo "Start (or update) them: docker compose up -d --build --remove-orphans"
