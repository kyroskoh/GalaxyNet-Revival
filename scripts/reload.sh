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
# without Docker (scripts/install-native.sh): reload the systemd units running here
if command -v systemctl >/dev/null 2>&1; then
	# the units install-native.sh makes (not galaxynet-firewall, which firewall.sh installs on Docker machines too)
	units=$(systemctl list-units --type=service --state=active --plain --no-legend 'galaxynet-ircd@*' 'galaxynet-services@*' 2>/dev/null | awk '{print $1}')
	if [ -n "$units" ]; then
		for u in $units; do systemctl reload "$u" && echo "reloaded $u" || echo "FAILED on $u: see journalctl -u $u" >&2; done
		exit 0
	fi
fi
command -v docker >/dev/null || { echo "docker not found: restart the servers to apply"; exit 1; }
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac; [ -f "$ENVFILE" ] && . "$ENVFILE"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; . ./scripts/topology.sh; set +a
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
for svc in services services2; do
	echo "$running" | grep -qx "$svc" || continue
	# a standing-by services2 has no Anope running: it reads the config when it takes over
	docker compose exec -T "$svc" sh -c '/galaxynet/scripts/gen-anope.sh /opt/anope/conf && chown anope /opt/anope/conf/*.conf \
		&& if pgrep -x services >/dev/null; then kill -HUP $(cat /opt/anope/data/services.pid); fi' \
		&& echo "reloaded $svc"
done
# the web chat reads its certificate when it starts: restart it on a new one
if echo "$running" | grep -qx webchat; then
	if ! docker compose exec -T webchat sh -c 'cmp -s /galaxynet/secrets/tls/webchat.cert.pem "$THELOUNGE_HOME/tls/cert.pem" || [ ! -s /galaxynet/secrets/tls/webchat.cert.pem ]'; then
		docker compose restart webchat >/dev/null && echo "restarted webchat (new certificate)"
	fi
fi
