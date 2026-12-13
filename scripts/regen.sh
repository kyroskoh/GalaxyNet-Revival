#!/bin/sh
# regen.sh - (inside an UnrealIRCd container) regenerates topology.conf and
# opers.conf from .env / secrets/opers.conf and rehashes the server.
# Used by the entrypoint at start and by scripts/oper.sh apply.
#   regen.sh [--no-rehash]
set -eu
. /galaxynet/scripts/load-env.sh
. /galaxynet/scripts/network-defaults.sh
. /galaxynet/scripts/topology.sh
C=/opt/unrealircd/conf
export TOPOLOGY_JSON=/opt/unrealircd/data/topology.json
/galaxynet/scripts/gen-unreal-topology.sh "$SERVER_ID" > "$C/topology.conf.new"
/galaxynet/scripts/gen-unreal-opers.sh "$SERVER_ID" /galaxynet/secrets/opers.conf "$C/galaxynet-linkpolicy.txt" > "$C/opers.conf.new"
mv "$C/topology.conf.new" "$C/topology.conf"
mv "$C/opers.conf.new" "$C/opers.conf"
chmod 600 "$C/topology.conf" "$C/opers.conf"
chown ircd:ircd "$C/topology.conf" "$C/opers.conf" "$C/galaxynet-linkpolicy.txt" "$TOPOLOGY_JSON" 2>/dev/null || true
if [ "${1:-}" != "--no-rehash" ]; then
	setpriv --reuid=ircd --regid=ircd --init-groups /opt/unrealircd/unrealircd rehash
fi
