#!/bin/sh
# motd.sh - the servers' MOTD, from unrealircd/conf/motd/ (default.motd, or
# <id>.motd for one server; the placeholders are listed in default.motd).
#
#   scripts/motd.sh show [<id>]   what <id> (default: the first leaf) shows, from the files here
#   scripts/motd.sh apply         give the running servers on this machine the MOTD now
#
# After editing a .motd file: apply here, then pull and apply on the other machines.
set -eu
cd "$(dirname "$0")/.."
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac
[ -f "$ENVFILE" ] && . "$ENVFILE"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; . ./scripts/topology.sh; set +a
case "${1:-show}" in
show)
	id=${2:-$(topo_leaves | awk '{print $1}')}
	topo_in "$id" "$(topo_all)" || { echo "no server $id: one of $(topo_all)" >&2; exit 1; }
	GALAXYNET_CONF=./unrealircd/conf ./scripts/gen-unreal-motd.sh "$id"
	;;
apply)
	if command -v systemctl >/dev/null 2>&1; then
		units=$(systemctl list-units --type=service --state=active --plain --no-legend 'galaxynet-ircd@*' 2>/dev/null | awk '{print $1}')
		if [ -n "$units" ]; then
			for u in $units; do systemctl reload "$u" && echo "new MOTD on $u"; done
			exit 0
		fi
	fi
	running=$(docker compose ps --services --status running 2>/dev/null || true)
	n=0
	for id in $(topo_all); do
		echo "$running" | grep -qx "$id" || continue
		if docker compose exec -T "$id" /galaxynet/scripts/regen.sh >/dev/null; then
			echo "new MOTD on $id ($(topo_name "$id"))"; n=$((n + 1))
		else
			echo "FAILED on $id: see docker compose logs $id" >&2
		fi
	done
	[ "$n" -gt 0 ] || echo "no server runs on this machine"
	;;
*) echo "usage: scripts/motd.sh show [<id>] | apply" >&2; exit 1 ;;
esac
