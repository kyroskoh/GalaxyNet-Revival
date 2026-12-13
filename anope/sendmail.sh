#!/bin/sh
# galaxynet-sendmail: Anope's "sendmail" for the GalaxyNet revival.
# Anope pipes in a whole message (headers + body) ending with a lone "." line.
#   MAIL_MODE=file  save it to /opt/anope/data/outbox/*.eml (to check the templates)
#   MAIL_MODE=smtp  send it with msmtp through SMTP_HOST (see secrets/galaxynet.env)
set -e
msg=$(mktemp)
trap 'rm -f "$msg"' EXIT
sed -e '${/^\.\r\{0,1\}$/d;}' > "$msg"     # drop the sendmail-style "." terminator
case "${MAIL_MODE:-off}" in
	file)
		d=/opt/anope/data/outbox
		mkdir -p "$d"
		cp "$msg" "$d/$(date +%Y%m%d-%H%M%S)-$$.eml" ;;
	smtp)
		exec msmtp -C /opt/anope/conf/msmtprc -t < "$msg" ;;
esac
