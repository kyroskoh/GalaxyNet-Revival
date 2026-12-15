#!/bin/sh
# regen.sh - (inside an UnrealIRCd container) takes the current common.conf and
# server.conf, regenerates topology.conf and opers.conf from .env /
# secrets/opers.conf (oper passwords as argon2 hashes), writes the MOTD (unrealircd/conf/motd/),
# takes a renewed certificate from
# secrets/tls/ and rehashes the server.
# Used by the entrypoint at start, scripts/reload.sh and scripts/oper.sh apply.
#   regen.sh [--no-rehash]
set -eu
. /galaxynet/scripts/load-env.sh
. /galaxynet/scripts/network-defaults.sh
. /galaxynet/scripts/topology.sh
C=/opt/unrealircd/conf
# the repository's common.conf and server.conf too, so a change to them needs no restart
G=${GALAXYNET_CONF:-/galaxynet/conf}
for f in common.conf:common.conf server.conf:unrealircd.conf; do
	if [ -f "$G/${f%%:*}" ] && ! cmp -s "$G/${f%%:*}" "$C/${f#*:}"; then
		cp "$G/${f%%:*}" "$C/${f#*:}.new" && chown ircd:ircd "$C/${f#*:}.new" 2>/dev/null; mv "$C/${f#*:}.new" "$C/${f#*:}"
	fi
done
export TOPOLOGY_JSON=/opt/unrealircd/data/topology.json
/galaxynet/scripts/gen-unreal-topology.sh "$SERVER_ID" > "$C/topology.conf.new"
/galaxynet/scripts/gen-unreal-opers.sh "$SERVER_ID" /galaxynet/secrets/opers.conf "$C/galaxynet-linkpolicy.txt" > "$C/opers.conf.new"
# the MOTD, from the repository's unrealircd/conf/motd/ (scripts/motd.sh)
if /galaxynet/scripts/gen-unreal-motd.sh "$SERVER_ID" > "$C/ircd.motd.new"; then
	chown ircd:ircd "$C/ircd.motd.new" 2>/dev/null || true; mv "$C/ircd.motd.new" "$C/ircd.motd"
else
	rm -f "$C/ircd.motd.new"; echo "regen.sh: no MOTD made, keeping the old one" >&2
fi
mv "$C/topology.conf.new" "$C/topology.conf"
mv "$C/opers.conf.new" "$C/opers.conf"
chmod 600 "$C/topology.conf" "$C/opers.conf"
chown ircd:ircd "$C/topology.conf" "$C/opers.conf" "$C/galaxynet-linkpolicy.txt" "$TOPOLOGY_JSON" 2>/dev/null || true

# a renewed certificate (scripts/letsencrypt.sh, issue-cert.sh): only a pair
# whose certificate matches its key replaces the one in use
tls=no
src=/galaxynet/secrets/tls/$SERVER_ID
if [ -f "$src.cert.pem" ] && [ -f "$src.key.pem" ] && \
   { ! cmp -s "$src.cert.pem" "$C/tls/server.cert.pem" || ! cmp -s "$src.key.pem" "$C/tls/server.key.pem"; }; then
	if [ "$(openssl x509 -in "$src.cert.pem" -noout -pubkey 2>/dev/null)" = "$(openssl pkey -in "$src.key.pem" -pubout 2>/dev/null)" ]; then
		cp "$src.cert.pem" "$C/tls/server.cert.pem.new"
		cp "$src.key.pem" "$C/tls/server.key.pem.new"
		chmod 600 "$C/tls/server.key.pem.new"
		chown ircd:ircd "$C/tls/server.cert.pem.new" "$C/tls/server.key.pem.new" 2>/dev/null || true
		mv "$C/tls/server.key.pem.new" "$C/tls/server.key.pem"
		mv "$C/tls/server.cert.pem.new" "$C/tls/server.cert.pem"
		tls=yes
	else
		echo "regen.sh: $src.cert.pem does not match $src.key.pem: keeping the certificate in use" >&2
	fi
fi
if [ "${1:-}" != "--no-rehash" ]; then
	setpriv --reuid=ircd --regid=ircd --init-groups /opt/unrealircd/unrealircd rehash
	[ "$tls" = no ] || setpriv --reuid=ircd --regid=ircd --init-groups /opt/unrealircd/unrealircd reloadtls
fi
