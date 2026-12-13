#!/bin/sh
# Picks this container's config (SERVER_CONF) and certificate (TLS_NAME),
# then runs UnrealIRCd in the foreground.
set -e
: "${SERVER_CONF:?set SERVER_CONF, e.g. hub.conf or leaf-sg1.conf}"
: "${TLS_NAME:?set TLS_NAME, e.g. hub or sg1}"
for v in LEAF_LINK_PASSWORD SERVICES_LINK_PASSWORD OPER_PASSWORD CLOAK_KEY_1; do
	eval "[ -n \"\${$v:-}\" ]" || { echo "Missing $v - run ./setup.sh and use secrets/galaxynet.env"; exit 1; }
done
C=/opt/unrealircd/conf
cp /galaxynet/conf/common.conf "$C/common.conf"
cp "/galaxynet/conf/$SERVER_CONF" "$C/unrealircd.conf"
cp "/galaxynet/tls/$TLS_NAME.cert.pem" "$C/tls/server.cert.pem"
cp "/galaxynet/tls/$TLS_NAME.key.pem"  "$C/tls/server.key.pem"
chmod 600 "$C/tls/server.key.pem"
exec /opt/unrealircd/bin/unrealircd -F
