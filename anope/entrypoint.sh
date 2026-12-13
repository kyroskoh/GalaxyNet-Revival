#!/bin/sh
# Installs the GalaxyNet config + secrets, fills in the network settings from
# .env ({{NAME}} placeholders, see scripts/render-conf.sh) and runs Anope.
set -e
. /galaxynet/scripts/network-defaults.sh
C=/opt/anope/conf
[ -f /galaxynet/secrets.conf ] || { echo "Missing secrets - run ./setup.sh first"; exit 1; }
cp /galaxynet/conf/*.conf "$C/"
cp /galaxynet/secrets.conf "$C/secrets.conf"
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

/galaxynet/scripts/render-conf.sh "$C"/*.conf
echo "$NETWORK_NAME: services as $SERVICES_NAME"

# secrets on the host are private (mode 600), so copy as root, then hand over
chown -R anope:anope "$C" /opt/anope/data
chmod 600 "$C/secrets.conf"
exec setpriv --reuid=anope --regid=anope --init-groups /opt/anope/bin/services --nofork --confdir="$C"
