#!/bin/sh
# firewall_test.sh - scripts/firewall.sh on this host's iptables, with a
# settings file of its own: the rules it writes into DOCKER-USER, the saved
# addresses, a name that does not resolve, and off. Puts DOCKER-USER and
# /etc/galaxynet-firewall.peers back as they were. Needs root and iptables.
set -u
cd "$(dirname "$0")/.."
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }
T=$(mktemp -d)
before=$(iptables -S DOCKER-USER 2>/dev/null)
[ -f /etc/galaxynet-firewall.peers ] && cp /etc/galaxynet-firewall.peers "$T/peers.bak"
restore() {
	iptables -F DOCKER-USER
	echo "$before" | grep '^-A DOCKER-USER' | sed 's/^-A //' | while read -r r; do eval "iptables -A $r"; done
	rm -f /etc/galaxynet-firewall.peers; [ -f "$T/peers.bak" ] && cp "$T/peers.bak" /etc/galaxynet-firewall.peers
	rm -rf "$T"
}
trap restore EXIT
# three machines, by IP and by a name this host resolves (localhost)
cat > "$T/env" <<'EOF'
SERVICES_DB=pgsql
SERVER_HUB_NA_ADDRESS=10.99.0.1
SERVER_UTAH_ADDRESS=10.99.0.2
DB_NODE_DB_WITNESS_ADDRESS=10.99.0.3
FIREWALL_PEERS=localhost
FIREWALL_INTERFACE=eth9
EOF
fw() { GALAXYNET_ENV="$T/env" ./scripts/firewall.sh "$@"; }
rules() { iptables -S DOCKER-USER | grep -- '-i eth9'; }

echo "== show"
out=$(fw show 2>&1)
for ip in 10.99.0.1 10.99.0.2 10.99.0.3 127.0.0.1; do echo "$out" | grep -q "  $ip$" || bad "show leaves out $ip"; done
echo "$out" | grep -q "ports: 5432,8008,2379,2380" && ok "show: the pgsql ports and four machines" || bad "show: $out"

echo "== apply"
fw apply >/dev/null || bad "apply failed"
[ "$(rules | grep -c ' -j ACCEPT')" = 4 ] && ok "four ACCEPT rules" || bad "ACCEPT rules: $(rules)"
[ "$(rules | tail -1)" = "-A DOCKER-USER -i eth9 -p tcp -m multiport --dports 5432,8008,2379,2380 -j DROP" ] && ok "then one DROP, last" || bad "last rule: $(rules | tail -1)"
rules | grep -q -- "-s 10.99.0.3/32 .* -j ACCEPT" && ok "the witness (DB_NODE_<NODE>_ADDRESS) is let in" || bad "no witness rule"
[ "$(sort /etc/galaxynet-firewall.peers | paste -sd' ')" = "10.99.0.1 10.99.0.2 10.99.0.3 127.0.0.1" ] && ok "the addresses are saved" || bad "saved: $(cat /etc/galaxynet-firewall.peers)"
fw apply >/dev/null
[ "$(rules | wc -l)" = 5 ] && ok "apply again: the same five rules, not twice" || bad "after a second apply: $(rules | wc -l) rules"

echo "== a name that does not resolve"
sed -i 's/^FIREWALL_PEERS=.*/FIREWALL_PEERS=localhost,nohost.invalid/' "$T/env"
out=$(fw apply 2>&1) && bad "apply went on" || { echo "$out" | grep -q "nohost.invalid" && ok "refused, naming it" || bad "$out"; }
[ "$(rules | wc -l)" = 5 ] && ok "and the rules in place are kept" || bad "rules changed"
echo "10.99.0.9" > /etc/galaxynet-firewall.peers
fw apply --saved >/dev/null && [ "$(rules | grep -c ACCEPT)" = 1 ] && rules | grep -q "10.99.0.9" && ok "apply --saved (the boot) uses the saved addresses, no DNS" || bad "--saved: $(rules)"

echo "== mysql"
printf 'SERVICES_DB=mysql\nSERVER_X_ADDRESS=10.99.0.1\nFIREWALL_INTERFACE=eth9\n' > "$T/env"
fw apply >/dev/null && rules | grep -q -- "--dports 3306,4444,4567,4568,9200 -j DROP" && ok "the MariaDB ports" || bad "mysql: $(rules)"

echo "== no machines in .env"
printf 'SERVICES_DB=pgsql\nFIREWALL_INTERFACE=eth9\n' > "$T/env"
out=$(fw apply 2>&1) && bad "applied with nobody let in" || { echo "$out" | grep -q "nothing would get through" && ok "refused: it would shut everyone out" || bad "$out"; }

echo "== off"
fw off >/dev/null && [ -z "$(rules)" ] && ok "DOCKER-USER emptied" || bad "off: $(rules)"
chmod 755 "$T"; chmod 644 "$T/env"
out=$(su nobody -s /bin/sh -c "GALAXYNET_ENV=$T/env ./scripts/firewall.sh apply" 2>&1) && bad "ran without root" || { echo "$out" | grep -q "as root" && ok "apply needs root" || bad "$out"; }

[ $rc = 0 ] && echo "FIREWALL TEST PASSED" || echo "FIREWALL TEST FAILED"
exit $rc
