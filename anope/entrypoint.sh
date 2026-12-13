#!/bin/sh
# Installs the GalaxyNet config + secrets and runs Anope in the foreground.
set -e
C=/opt/anope/conf
[ -f /galaxynet/secrets.conf ] || { echo "Missing secrets - run ./setup.sh first"; exit 1; }
cp /galaxynet/conf/*.conf "$C/"
cp /galaxynet/secrets.conf "$C/secrets.conf"
[ -f "$C/services.motd" ] || echo "Welcome to GalaxyNet Services." > "$C/services.motd"
# Mail (NS REGISTER sends the AUTH password + welcome mail)
case "${MAIL_MODE:-off}" in
	file|smtp)
		sed -i -e 's/^\(\s*usemail = \).*/\1yes/' \
		       -e "s|^\(\s*sendfrom = \).*|\1\"${MAIL_FROM:-pulsar@galaxynet.org}\"|" "$C/services.conf"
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
from ${MAIL_FROM:-pulsar@galaxynet.org}
${SMTP_USER:+user $SMTP_USER}
${SMTP_PASSWORD:+password $SMTP_PASSWORD}
RC
			chmod 600 "$C/msmtprc"
		fi
		echo "Mail: $MAIL_MODE (from ${MAIL_FROM:-pulsar@galaxynet.org})" ;;
esac

# secrets on the host are private (mode 600), so copy as root, then hand over
chown -R anope:anope "$C" /opt/anope/data
chmod 600 "$C/secrets.conf"
exec setpriv --reuid=anope --regid=anope --init-groups /opt/anope/bin/services --nofork --confdir="$C"
