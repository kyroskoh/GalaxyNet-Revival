#!/bin/sh
# gen-unreal-opers.sh <server id> <opers.conf> <policy file>
#
# Turns secrets/opers.conf (see scripts/oper.sh) into UnrealIRCd oper blocks
# for one server (stdout), and writes the policy file that the
# third/galaxynet_linkpolicy module reads (hub names + hub admins' scopes).
#
# opers.conf lines:  <name> <role> <servers> <password or $argon2 hash>
#   role     netadmin | hubadmin | serveradmin | helper | spamcom
#   servers  * or ids from HUBS/LEAVES, comma separated (hubadmin: their hubs,
#            serveradmin: their servers)
set -eu
DIR=$(dirname "$0")
. "$DIR/network-defaults.sh"
. "$DIR/topology.sh"
ME="$1"; OPERS="$2"; POLICY="$3"
q() { printf '"%s"' "$(printf '%s' "$1" | sed 's/["\\]/\\&/g')"; }

{
	for id in $(topo_hubs); do echo "hub $(topo_name "$id")"; done
} > "$POLICY.tmp"

echo "/* Generated from secrets/opers.conf by scripts/gen-unreal-opers.sh. Do not edit: use scripts/oper.sh */"
# break-glass network admin: only where OPER_PASSWORD is set
if [ -n "${OPER_PASSWORD:-}" ]; then
	cat <<OPER

oper admin {     /* break-glass network administrator (OPER_PASSWORD) */
	class opers;
	mask *;
	password $(q "$(topo_oper_password "$OPER_PASSWORD")");
	operclass netadmin;
	swhois $(q "is a $NETWORK_NAME IRC Administrator");
	vhost $(q "netadmin.$NETWORK_DOMAIN");
}
OPER
fi
[ -f "$OPERS" ] || { mv "$POLICY.tmp" "$POLICY"; exit 0; }

while read -r name role servers password rest; do
	case "$name" in ''|'#'*) continue ;; esac
	[ -n "${password:-}" ] || { echo "opers.conf: '$name' has no password" >&2; continue; }
	names=""
	if [ "$servers" != "*" ]; then
		for id in $(topo_list "$servers"); do
			[ "$(topo_role "$id")" != none ] || echo "opers.conf: $name: unknown server id '$id'" >&2
			names="$names $(topo_name "$id")"
		done
	fi
	case "$role" in
		netadmin)    class=netadmin; vhost="netadmin.$NETWORK_DOMAIN"; swhois="is a $NETWORK_NAME Network Administrator" ;;
		hubadmin)    class=hubadmin; vhost="hubadmin.$NETWORK_DOMAIN"; swhois="is a $NETWORK_NAME Hub Administrator${names:+ ($(echo $names | sed 's/ /, /g'))}"
		             [ "$servers" = "*" ] && { echo "opers.conf: hubadmin $name needs hub ids, not *" >&2; continue; }
		             echo "scope $name$names" >> "$POLICY.tmp" ;;
		serveradmin) class=locop;    vhost=""; swhois="is a $NETWORK_NAME Server Administrator"
		             # only on their own servers
		             [ "$servers" = "*" ] || topo_in "$ME" "$servers" || continue ;;
		helper)      class=helper;   vhost=""; swhois="is a $NETWORK_NAME Helper" ;;
		spamcom)     class=helper;   vhost=""; swhois="is on $NETWORK_NAME Spam-Com" ;;
		*) echo "opers.conf: $name: unknown role '$role'" >&2; continue ;;
	esac
	cat <<OPER

oper $(q "$name") {     /* $role${names:+:$names} */
	class opers;
	mask *;
	password $(q "$(topo_oper_password "$password")");
	operclass $class;
	swhois $(q "$swhois");
${vhost:+	vhost $(q "$vhost");
}}
OPER
done < "$OPERS"
mv "$POLICY.tmp" "$POLICY"
