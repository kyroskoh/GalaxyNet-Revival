#!/bin/sh
# firewall.sh - the database ports only from the network's own machines.
# Docker publishes ports past ufw, so the rules go in iptables' DOCKER-USER
# chain: the database ports (5432, 8008, 2379, 2380 for pgsql; 3306, 4444,
# 4567, 4568, 9200 for mysql) take connections from the machines in .env (every
# SERVER_<ID>_ADDRESS and DB_NODE_<NODE>_ADDRESS, the witness included, and
# FIREWALL_PEERS) and drop everyone else's. IRC, the web chat and SSH are not
# touched.
#
#   sudo ./scripts/firewall.sh show       what apply would do, the names resolved
#   sudo ./scripts/firewall.sh apply      resolve the names, apply, and save the addresses
#   sudo ./scripts/firewall.sh install    apply, and again at every boot (systemd, after Docker)
#   sudo ./scripts/firewall.sh off        open the ports again and remove the boot unit
#
# The boot unit applies the saved addresses (/etc/galaxynet-firewall.peers), so
# it needs no DNS. After an address changes, run apply again on every machine.
# A name that does not resolve stops apply before anything changes.
# Settings: FIREWALL_PEERS, FIREWALL_PORTS, FIREWALL_INTERFACE.
set -eu
cd "$(dirname "$0")/.."
HERE=$PWD
SAVED=/etc/galaxynet-firewall.peers
UNIT=/etc/systemd/system/galaxynet-firewall.service
die() { echo "firewall: $*" >&2; exit 1; }
set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; [ -f ./.env.local ] && . ./.env.local; set +a

cmd=${1:-show}
need_root() { [ "$(id -u)" = 0 ] || die "run it as root: sudo $0 $cmd"; command -v iptables >/dev/null || die "iptables is not installed"; }

ports() {
	if [ -n "${FIREWALL_PORTS:-}" ]; then echo "$FIREWALL_PORTS"
	elif [ "${SERVICES_DB:-}" = mysql ]; then echo 3306,4444,4567,4568,9200
	else echo 5432,8008,2379,2380; fi
}
iface() {
	[ -n "${FIREWALL_INTERFACE:-}" ] && { echo "$FIREWALL_INTERFACE"; return; }
	ip -o -4 route show default 2>/dev/null | awk '{print $5; exit}'
}
# the machines: the addresses of every server and database node, and FIREWALL_PEERS
names() {
	env | sed -n 's/^\(SERVER_[A-Z0-9_]*_ADDRESS\|DB_NODE_[A-Z0-9_]*_ADDRESS\)=\(..*\)$/\2/p'
	echo "${FIREWALL_PEERS:-}" | tr ', ' '\n\n'
}
resolve() {   # every name's IPv4 addresses, one per line; fails on a name without any
	bad=""
	for n in $(names | sed '/^$/d' | sort -u); do
		case "$n" in
			*[!0-9./]*) ips=$(getent ahostsv4 "$n" 2>/dev/null | awk '{print $1}' | sort -u)
				[ -n "$ips" ] || { bad="$bad $n"; continue; }
				echo "$ips" ;;
			*) echo "$n" ;;
		esac
	done
	[ -z "$bad" ] || { echo "firewall: these names do not resolve:$bad (nothing changed)" >&2; return 1; }
}
apply_ips() {   # apply_ips <file of addresses>
	i=$(iface); [ -n "$i" ] || die "no default route: set FIREWALL_INTERFACE"
	p=$(ports)
	[ -s "$1" ] || die "no machines found in .env: nothing would get through, so nothing changed"
	iptables -N DOCKER-USER 2>/dev/null || true
	iptables -F DOCKER-USER
	while read -r ip; do
		[ -n "$ip" ] && iptables -A DOCKER-USER -i "$i" -p tcp -s "$ip" -m multiport --dports "$p" -j ACCEPT
	done < "$1"
	iptables -A DOCKER-USER -i "$i" -p tcp -m multiport --dports "$p" -j DROP
	echo "firewall: ports $p on $i only from $(paste -sd' ' "$1")"
}

case "$cmd" in
show)
	echo "interface: $(iface)    ports: $(ports)"
	echo "allowed:"
	resolve | sed 's/^/  /' || exit 1
	if command -v iptables >/dev/null && [ "$(id -u)" = 0 ]; then echo "now in DOCKER-USER:"; iptables -S DOCKER-USER 2>/dev/null | sed 's/^/  /'; fi ;;
apply)
	need_root
	tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
	if [ "${2:-}" = --saved ]; then
		[ -s "$SAVED" ] || die "no $SAVED: run $0 apply first"
		cp "$SAVED" "$tmp"
	else
		resolve > "$tmp" || exit 1
	fi
	apply_ips "$tmp"
	[ "${2:-}" = --saved ] || { install -m 644 "$tmp" "$SAVED"; echo "firewall: saved in $SAVED (applied at boot by $0 install)"; } ;;
install)
	need_root
	"$0" apply
	command -v systemctl >/dev/null || die "no systemd here: run $0 apply --saved after Docker starts at boot"
	cat > "$UNIT" <<EOF
[Unit]
Description=GalaxyNet firewall: the database ports only from the network's machines
After=docker.service
Wants=docker.service

[Service]
Type=oneshot
ExecStart=$HERE/scripts/firewall.sh apply --saved
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
	systemctl daemon-reload
	systemctl enable galaxynet-firewall.service >/dev/null 2>&1
	echo "firewall: applied at every boot ($UNIT)" ;;
off)
	need_root
	iptables -F DOCKER-USER 2>/dev/null || true
	if [ -f "$UNIT" ]; then systemctl disable galaxynet-firewall.service >/dev/null 2>&1 || true; rm -f "$UNIT"; systemctl daemon-reload 2>/dev/null || true; fi
	echo "firewall: DOCKER-USER emptied: the database ports are open again, and nothing is applied at boot" ;;
*) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
