#!/bin/sh
# Picks this container's config and certificate, fills in the network settings
# from .env (scripts/network-defaults.sh), then runs UnrealIRCd in the foreground.
#   hub : SERVER_CONF=hub.conf  TLS_NAME=hub
#   leaf: SERVER_CONF=leaf.conf LEAF_NUMBER=1|2|...   (name, SID and cert follow)
set -e
. /galaxynet/scripts/network-defaults.sh

if [ -n "${LEAF_NUMBER:-}" ]; then
	eval "LEAF_NAME=\${LEAF${LEAF_NUMBER}_NAME:-sg${LEAF_NUMBER}.$NETWORK_DOMAIN}"
	: "${LEAF_SID:=$(printf '%03d' $((LEAF_NUMBER + 1)))}"
	: "${TLS_NAME:=sg$LEAF_NUMBER}"
	eval "LEAF_ADMIN_PASSWORD=\${LEAF${LEAF_NUMBER}_ADMIN_PASSWORD:-}"
	if [ -z "$LEAF_ADMIN_PASSWORD" ]; then
		LEAF_ADMIN_PASSWORD=$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 24)
		echo "No LEAF${LEAF_NUMBER}_ADMIN_PASSWORD in secrets/galaxynet.env: /oper leafadmin is disabled on this leaf"
	fi
	export LEAF_NAME LEAF_SID TLS_NAME LEAF_NUMBER LEAF_ADMIN_PASSWORD
fi
: "${SERVER_CONF:?set SERVER_CONF: hub.conf or leaf.conf}"
: "${TLS_NAME:?set TLS_NAME (hub) or LEAF_NUMBER (leaves)}"
for v in HUB_SPKIFP SERVICES_LINK_PASSWORD OPER_PASSWORD CLOAK_KEY_1; do
	eval "[ -n \"\${$v:-}\" ]" || { echo "Missing $v - run ./setup.sh and use secrets/galaxynet.env"; exit 1; }
done
echo "$NETWORK_NAME: starting ${LEAF_NAME:-$HUB_NAME}"

C=/opt/unrealircd/conf
cp /galaxynet/conf/common.conf "$C/common.conf"
cp "/galaxynet/conf/$SERVER_CONF" "$C/unrealircd.conf"
# secrets/ on the host is private (mode 600), so copy as root, then hand over
cp "/galaxynet/tls/$TLS_NAME.cert.pem" "$C/tls/server.cert.pem"
cp "/galaxynet/tls/$TLS_NAME.key.pem"  "$C/tls/server.key.pem"
chmod 600 "$C/tls/server.key.pem"
chown -R ircd:ircd /opt/unrealircd/conf /opt/unrealircd/data
exec setpriv --reuid=ircd --regid=ircd --init-groups /opt/unrealircd/bin/unrealircd -F
