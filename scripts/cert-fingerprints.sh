#!/bin/sh
# cert-fingerprints.sh [id ...]
#
# Servers recognise each other by the SPKI fingerprint of their certificate's key
# (UnrealIRCd "spkifp"). This writes <ID>_SPKIFP to secrets/galaxynet.env from
# secrets/tls/<id>.cert.pem - for every server in HUBS / LEAVES, or just the ids
# given - and shows each certificate.
# Run it after putting in certificates yourself (CERT_MODE=external), then
# restart: docker compose up -d --force-recreate
set -eu
cd "$(dirname "$0")/.."
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac; [ -f "$ENVFILE" ] && . "$ENVFILE"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; . ./scripts/topology.sh; set +a
S=secrets
ENV="$S/galaxynet.env"
[ -f "$ENV" ] || { echo "Run ./setup.sh first"; exit 1; }

ids="$*"
[ -n "$ids" ] || ids=$(topo_all)
for id in $ids; do
	c="$S/tls/$id.cert.pem"
	[ -f "$c" ] || { echo "missing $c"; exit 1; }
	[ -f "$S/tls/$id.key.pem" ] || { echo "missing $S/tls/$id.key.pem"; exit 1; }
	fp=$(openssl x509 -in "$c" -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256 -binary | base64)
	[ "$(topo_role "$id")" != none ] || continue
	var="$(topo_upper "$id")_SPKIFP"
	if grep -q "^$var=" "$ENV"; then
		sed -i "s|^$var=.*|$var=$fp|" "$ENV"
	else
		echo "$var=$fp" >> "$ENV"
	fi
	printf '%-4s %s\n     %s\n     %s\n     %s=%s\n' "$id" \
		"$(openssl x509 -in "$c" -noout -subject)" "$(openssl x509 -in "$c" -noout -issuer)" \
		"$(openssl x509 -in "$c" -noout -ext subjectAltName 2>/dev/null | tail -n +2 | sed 's/^ *//'), until $(openssl x509 -in "$c" -noout -enddate | cut -d= -f2)" \
		"$var" "$fp"
done
