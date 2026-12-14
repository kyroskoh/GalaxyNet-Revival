#!/bin/sh
# Starts one UnrealIRCd server of the network.
#   SERVER_ID   which server this is: an id from HUBS or LEAVES in .env
#               (older setups: SERVER_CONF=hub.conf -> hub, LEAF_NUMBER=n -> sg<n>)
# Generates its config from .env + secrets (scripts/regen.sh), starts linkd
# (automatic linking and link optimisation) and runs UnrealIRCd.
set -e
. /galaxynet/scripts/network-defaults.sh
. /galaxynet/scripts/topology.sh

if [ -z "${SERVER_ID:-}" ]; then
	if [ -n "${LEAF_NUMBER:-}" ]; then SERVER_ID="sg$LEAF_NUMBER"
	elif [ "${SERVER_CONF:-}" = hub.conf ]; then SERVER_ID=hub
	else echo "Set SERVER_ID to one of: $(topo_all)"; exit 1; fi
fi
export SERVER_ID
# Every server needs the network's cloak keys (the same on all servers).
# OPER_PASSWORD (break-glass /oper admin) is optional: leave it out on servers
# run by people who should not be network admins. SERVICES_LINK_PASSWORD is
# only needed on the hubs services link to (SERVICES_HUBS).
for v in CLOAK_KEY_1 CLOAK_KEY_2 CLOAK_KEY_3; do
	eval "[ -n \"\${$v:-}\" ]" || { echo "Missing $v - run ./setup.sh and use secrets/galaxynet.env"; exit 1; }
done
# /DIE and /RESTART need a password: make one up for this server if none is set
[ -n "${DIE_PASSWORD:-}" ] || export DIE_PASSWORD="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
echo "$NETWORK_NAME: starting $SERVER_ID = $(topo_name "$SERVER_ID") ($(topo_role "$SERVER_ID"))"

C=/opt/unrealircd/conf
# the repository's unrealircd/conf (mounted in Docker; GALAXYNET_CONF without Docker)
G=${GALAXYNET_CONF:-/galaxynet/conf}
cp "$G/common.conf" "$C/common.conf"
cp "$G/server.conf" "$C/unrealircd.conf"
# secrets/ on the host is private (mode 600), so copy as root, then hand over
cp "/galaxynet/secrets/tls/$SERVER_ID.cert.pem" "$C/tls/server.cert.pem"
cp "/galaxynet/secrets/tls/$SERVER_ID.key.pem"  "$C/tls/server.key.pem"
chmod 600 "$C/tls/server.key.pem"
chown -R ircd:ircd /opt/unrealircd/conf /opt/unrealircd/data
/galaxynet/scripts/regen.sh --no-rehash

# linkd: links this server to the best hub and keeps the tree tidy (LINK_* in .env)
if [ "${LINKD:-yes}" = yes ]; then
	setpriv --reuid=ircd --regid=ircd --init-groups python3 /galaxynet/scripts/linkd.py &
fi
exec setpriv --reuid=ircd --regid=ircd --init-groups /opt/unrealircd/bin/unrealircd -F
