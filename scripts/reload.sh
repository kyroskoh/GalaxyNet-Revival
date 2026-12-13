#!/bin/sh
# reload.sh - apply changes to .env, secrets/galaxynet.env and secrets/opers.conf
# to the running servers and services on this machine, without restarting them.
#
#   scripts/reload.sh
#
# Every server regenerates its topology (links, listeners, its own admin) and
# opers, and rehashes; linkd picks up the new topology; services regenerate
# their uplinks and oper rights and rehash. Use it after adding a server,
# turning a leaf into a hub (move its id from LEAVES to HUBS), changing
# regions or SERVICES_HUBS, or issuing a certificate.
#
# Not covered (they need "docker compose up -d", which recreates the container):
# the published ports, LINK_* settings of linkd, and a new server's own container.
# Servers on other machines: copy the changed files there and run this there too.
set -eu
cd "$(dirname "$0")/.."
command -v docker >/dev/null || { echo "docker not found: restart the servers to apply"; exit 1; }
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; [ -f "$ENVFILE" ] && . "$ENVFILE"; . ./scripts/network-defaults.sh; . ./scripts/topology.sh; set +a
topo_check
running=$(docker compose ps --services --status running 2>/dev/null || true)
for id in $(topo_all); do
	echo "$running" | grep -qx "$id" || continue
	if docker compose exec -T "$id" /galaxynet/scripts/regen.sh >/dev/null; then
		echo "reloaded $id ($(topo_name "$id"), $(topo_role "$id"))"
	else
		echo "FAILED on $id: see docker compose logs $id" >&2
	fi
done
if echo "$running" | grep -qx services; then
	docker compose exec -T services sh -c '/galaxynet/scripts/gen-anope.sh /opt/anope/conf && chown anope /opt/anope/conf/*.conf && kill -HUP $(cat /opt/anope/data/services.pid)' \
		&& echo "reloaded services"
fi
