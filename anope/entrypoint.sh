#!/bin/sh
# Installs the GalaxyNet config + secrets, fills in the network settings from
# .env ({{NAME}} placeholders, see scripts/render-conf.sh) and runs Anope.
set -e
. /galaxynet/scripts/network-defaults.sh
. /galaxynet/scripts/topology.sh
C=/opt/anope/conf
# which services process this is: services (default) or services2. It links as
# that name and shows the other one behind it (galaxynet.conf, services2).
case "${SERVICES_INSTANCE:-services}" in
	services2) SERVICES_SELF=$SERVICES2_NAME ;;
	*) SERVICES_SELF=$SERVICES_NAME ;;
esac
export SERVICES_SELF
[ -f /galaxynet/secrets/anope-secrets.conf ] || { echo "Missing secrets - run ./setup.sh first"; exit 1; }
# the repository's anope/conf (mounted in Docker; GALAXYNET_CONF without Docker)
cp "${GALAXYNET_CONF:-/galaxynet/conf}"/*.conf "$C/"
# secrets.conf from setup.sh: keep its oper block; uplinks now come from SERVICES_HUBS
awk '/^uplink/{skip=1} skip&&/^}/{skip=0; next} !skip' /galaxynet/secrets/anope-secrets.conf > "$C/secrets.conf"
[ -f "$C/services.motd" ] || echo "Welcome to $NETWORK_NAME Services." > "$C/services.motd"

# Mail (NS REGISTER and NOVA APPROVE send the galaxynet.conf templates)
MAIL_ENABLED=no
case "${MAIL_MODE:-off}" in
	file|smtp)
		MAIL_ENABLED=yes
		if [ "$MAIL_MODE" = smtp ]; then
			: "${SMTP_HOST:?MAIL_MODE=smtp needs SMTP_HOST}"
			auth=off; [ -n "${SMTP_USER:-}" ] && auth=on
			cat > "$C/msmtprc" <<RC
defaults
auth $auth
tls ${SMTP_TLS:-on}
tls_trust_file /etc/ssl/certs/ca-certificates.crt
account default
host $SMTP_HOST
port ${SMTP_PORT:-587}
from $MAIL_FROM
${SMTP_USER:+user $SMTP_USER}
${SMTP_PASSWORD:+password $SMTP_PASSWORD}
RC
			chmod 600 "$C/msmtprc"
		fi
		echo "Mail: $MAIL_MODE (from $MAIL_FROM)" ;;
esac
export MAIL_ENABLED

/galaxynet/scripts/gen-anope.sh "$C"
/galaxynet/scripts/render-conf.sh "$C"/*.conf
/galaxynet/scripts/gen-twins.sh "$C"
echo "$NETWORK_NAME: services as $SERVICES_SELF${SERVICES2_BOTS:+ ($SERVICES2_BOTS on $SERVICES2_NAME)}, uplinks: ${SERVICES_HUBS:-$HUBS}"

# the database: a file, or a shared MySQL/MariaDB or PostgreSQL (failover.sh
# writes database.conf)
case "${SERVICES_DB:-flatfile}" in
	flatfile)
		echo 'module { name = "db_flatfile"; database = "anope.db"; keepbackups = 7; fork = no; }' > "$C/database.conf" ;;
	mysql|pgsql)
		: "${DB_PASSWORD:?SERVICES_DB=$SERVICES_DB needs DB_PASSWORD in secrets/galaxynet.env}" ;;
	*) echo "SERVICES_DB: flatfile, mysql or pgsql" >&2; exit 1 ;;
esac

# secrets on the host are private (mode 600), so copy as root, then hand over
chown -R anope:anope "$C" /opt/anope/data
chmod 600 "$C/secrets.conf"
if [ "${SERVICES_DB:-flatfile}" != flatfile ]; then
	# services or services2: runs Anope only while it holds the lease
	exec /usr/local/bin/galaxynet-failover
fi
exec setpriv --reuid=anope --regid=anope --init-groups /opt/anope/bin/services --nofork --confdir="$C"
