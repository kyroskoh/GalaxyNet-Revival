#!/bin/sh
# The web chat's start: writes The Lounge's config.js from .env and
# secrets/galaxynet.env, takes the certificate for WEBCHAT_HOST from
# secrets/tls/webchat.*.pem (scripts/letsencrypt.sh issue webchat <name>), and
# runs The Lounge as user lounge, serving HTTPS on 9000.
set -eu
H=$THELOUNGE_HOME
D=${NETWORK_DOMAIN:-galaxynet.cc}
export WEBCHAT_HOST="${WEBCHAT_HOST:-chat.$D}"
export WEBCHAT_IRC_HOST="${WEBCHAT_IRC_HOST:-${IRC_HOSTNAME:-irc.$D}}"
export WEBCHAT_IRC_PORT="${WEBCHAT_IRC_PORT:-6697}"
export WEBCHAT_CHANNELS="${WEBCHAT_CHANNELS:-${HELP_CHANNEL:-#Cservice}}"
export WEBCHAT_NICK="${WEBCHAT_NICK:-Galaxy%%%%}"
export NETWORK_NAME="${NETWORK_NAME:-GalaxyNet}"
# the IRC servers' certificates: checked when a public CA signed them
case "${WEBCHAT_VERIFY_TLS:-}" in
	yes|no) ;;
	*) case "${CERT_MODE:-selfsigned}" in acme|external) WEBCHAT_VERIFY_TLS=yes ;; *) WEBCHAT_VERIFY_TLS=no ;; esac ;;
esac
export WEBCHAT_VERIFY_TLS
export WEBCHAT_WEBIRC_PASSWORD="${WEBCHAT_WEBIRC_PASSWORD:-}"

mkdir -p "$H/tls"
src=/galaxynet/secrets/tls/webchat
if [ -s "$src.cert.pem" ] && [ -s "$src.key.pem" ]; then
	cp "$src.cert.pem" "$H/tls/cert.pem"; cp "$src.key.pem" "$H/tls/key.pem"
	echo "webchat: certificate from secrets/tls/webchat.cert.pem"
else
	# until there is a real one: browsers warn about this one
	[ -s "$H/tls/selfsigned.pem" ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 825 \
		-subj "/CN=$WEBCHAT_HOST" -addext "subjectAltName=DNS:$WEBCHAT_HOST" \
		-keyout "$H/tls/selfsigned.key" -out "$H/tls/selfsigned.pem" 2>/dev/null
	cp "$H/tls/selfsigned.pem" "$H/tls/cert.pem"; cp "$H/tls/selfsigned.key" "$H/tls/key.pem"
	echo "webchat: no secrets/tls/webchat.cert.pem: a self-signed certificate for $WEBCHAT_HOST (browsers warn)." \
		"Issue one: ./scripts/letsencrypt.sh issue webchat $WEBCHAT_HOST"
fi
chmod 600 "$H/tls/key.pem"

# GalaxyNet's package (webchat/lounge): a stylesheet for phones, on every theme.
# Copied at every start, so a new image brings its new version.
mkdir -p "$H/packages/node_modules"
rm -rf "$H/packages/node_modules/thelounge-galaxynet"
cp -r /opt/galaxynet-lounge "$H/packages/node_modules/thelounge-galaxynet"
printf '{\n\t"private": true,\n\t"description": "Written by webchat/entrypoint.sh",\n\t"dependencies": { "thelounge-galaxynet": "1.0.0" }\n}\n' > "$H/packages/package.json"

# config.js, values escaped by JSON.stringify
node - <<'JS'
const e = process.env, s = JSON.stringify;
const chans = (e.WEBCHAT_CHANNELS || "").split(/[\s,]+/).filter(Boolean).join(",");
const webirc = e.WEBCHAT_WEBIRC_PASSWORD ? `{ ${s(e.WEBCHAT_IRC_HOST)}: ${s(e.WEBCHAT_WEBIRC_PASSWORD)} }` : "null";
require("fs").writeFileSync(e.THELOUNGE_HOME + "/config.js", `"use strict";
// Written by webchat/entrypoint.sh at every start: change .env instead.
module.exports = {
	public: true,
	host: undefined,
	port: 9000,
	reverseProxy: false,
	https: {
		enable: true,
		key: ${s(e.THELOUNGE_HOME + "/tls/key.pem")},
		certificate: ${s(e.THELOUNGE_HOME + "/tls/cert.pem")},
		ca: "",
	},
	theme: "default",
	prefetch: false,
	disableMediaPreview: true,
	prefetchStorage: false,
	fileUpload: { enable: false },
	maxHistory: 1000,
	lockNetwork: true,
	defaults: {
		name: ${s(e.NETWORK_NAME)},
		host: ${s(e.WEBCHAT_IRC_HOST)},
		port: ${Number(e.WEBCHAT_IRC_PORT) || 6697},
		password: "",
		tls: true,
		rejectUnauthorized: ${e.WEBCHAT_VERIFY_TLS === "yes"},
		nick: ${s(e.WEBCHAT_NICK)},
		username: "webchat",
		realname: ${s(e.NETWORK_NAME + " web chat")},
		join: ${s(chans)},
		leaveMessage: ${s("Leaving " + e.NETWORK_NAME + " web chat")},
	},
	identd: { enable: false },
	webirc: ${webirc},
	ldap: { enable: false },
	debug: { ircFramework: false, raw: false },
};
`);
JS
chown -R lounge:lounge "$H"
echo "webchat: https://$WEBCHAT_HOST -> $WEBCHAT_IRC_HOST:+$WEBCHAT_IRC_PORT (SSL, certificate check: $WEBCHAT_VERIFY_TLS, WEBIRC: $([ -n "$WEBCHAT_WEBIRC_PASSWORD" ] && echo on || echo off))"
exec setpriv --reuid=lounge --regid=lounge --init-groups env HOME="$H" THELOUNGE_HOME="$H" thelounge start
