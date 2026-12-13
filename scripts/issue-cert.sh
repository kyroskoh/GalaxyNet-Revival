#!/bin/sh
# issue-cert.sh [--new-key] <id> [hostname] [extra SAN ...]
#
# Issues secrets/tls/<id>.cert.pem and <id>.key.pem the way CERT_MODE in .env says:
#   selfsigned  a self-signed certificate (the default)
#   ca          signed by the network CA in secrets/ca/. The CA is created on first
#               use, or put your own (trusted / company / intermediate) CA's ca.crt
#               and ca.key there first.
#   external    nothing is issued here: put the files from your CA (for example
#               Let's Encrypt) in secrets/tls/ and run scripts/cert-fingerprints.sh
#
#   <id>      hub, sg1, sg2, ... for the IRC servers, or any name (webchat, ...)
#   hostname  default: HUB_NAME for hub, LEAF<n>_NAME for sg<n>; needed for other ids
#   SAN       extra names: www.example.org, DNS:x, IP:203.0.113.7
#
# Every certificate gets its hostname as a SAN; leaves also get IRC_HOSTNAME, and
# CERT_WILDCARD=yes adds *.NETWORK_DOMAIN. CERT_EXTRA_SANS adds names to every one.
# An existing key is kept, so a renewal keeps the fingerprint the servers pin.
# For hub / sg<n> the fingerprint (HUB_SPKIFP / SG<n>_SPKIFP) is written to
# secrets/galaxynet.env.
set -eu
cd "$(dirname "$0")/.."
set -a
[ -f .env ] && . ./.env
. ./scripts/network-defaults.sh
set +a

NEWKEY=no
[ "${1:-}" = "--new-key" ] && { NEWKEY=yes; shift; }
ID="${1:?usage: issue-cert.sh [--new-key] <id> [hostname] [extra SAN ...]}"; shift
case "$ID" in
	hub) HOST="${1:-$HUB_NAME}" ;;
	sg[0-9]*) n=${ID#sg}; eval "HOST=\${1:-\${LEAF${n}_NAME:-sg$n.$NETWORK_DOMAIN}}" ;;
	*) HOST="${1:?hostname needed for $ID}" ;;
esac
[ $# -gt 0 ] && shift

case "$CERT_MODE" in
	selfsigned|ca) ;;
	external) echo "CERT_MODE=external: put $ID.cert.pem (with its chain) and $ID.key.pem in secrets/tls/, then run scripts/cert-fingerprints.sh"; exit 1 ;;
	*) echo "CERT_MODE must be selfsigned, ca or external (is: $CERT_MODE)"; exit 1 ;;
esac

S=secrets
mkdir -p "$S/tls" "$S/ca"
chmod 700 "$S" 2>/dev/null || true
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

newkey() { # newkey <file> [ca]
	if [ "$CERT_KEY_TYPE" = rsa ]; then
		bits=3072; [ -n "${2:-}" ] && bits=4096
		openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:$bits -out "$1" 2>/dev/null
	else
		openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 -out "$1" 2>/dev/null
	fi
	chmod 600 "$1"
}

# ---- the network CA (CERT_MODE=ca) ----
if [ "$CERT_MODE" = ca ] && [ ! -f "$S/ca/ca.crt" ]; then
	[ -f "$S/ca/ca.key" ] && { echo "secrets/ca/ca.key exists but ca.crt is missing"; exit 1; }
	newkey "$S/ca/ca.key" ca
	cat > "$TMP/ca.ext" <<EXT
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
EXT
	openssl req -new -key "$S/ca/ca.key" -subj "/O=$NETWORK_NAME/CN=$CA_NAME" -out "$TMP/ca.csr"
	openssl x509 -req -in "$TMP/ca.csr" -signkey "$S/ca/ca.key" -days "$CA_DAYS" \
		-set_serial "0x$(openssl rand -hex 16)" -extfile "$TMP/ca.ext" -out "$S/ca/ca.crt" 2>/dev/null
	echo "Created the $NETWORK_NAME CA: secrets/ca/ca.crt (give this to users), secrets/ca/ca.key (keep private)"
fi

# ---- subject alternative names ----
SANS=""
add_san() {
	for s in $(echo "$1" | tr ',' ' '); do
		case "$s" in DNS:*|IP:*) ;; *[!0-9.]*) s="DNS:$s" ;; *) s="IP:$s" ;; esac
		case ",$SANS," in *",$s,"*) ;; *) SANS="${SANS:+$SANS,}$s" ;; esac
	done
}
add_san "$HOST"
case "$ID" in sg[0-9]*) add_san "$IRC_HOSTNAME" ;; esac
[ "$CERT_WILDCARD" = yes ] && add_san "*.$NETWORK_DOMAIN,$NETWORK_DOMAIN"
[ -n "$CERT_EXTRA_SANS" ] && add_san "$CERT_EXTRA_SANS"
for extra in "$@"; do add_san "$extra"; done

# ---- key (kept on renewal) + certificate ----
KEY="$S/tls/$ID.key.pem"
if [ "$NEWKEY" = yes ] || [ ! -f "$KEY" ]; then newkey "$KEY"; fi
cat > "$TMP/srv.ext" <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth,clientAuth
subjectAltName=$SANS
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid
EXT
openssl req -new -key "$KEY" -subj "/O=$NETWORK_NAME/CN=$HOST" -out "$TMP/srv.csr"
SERIAL="0x$(openssl rand -hex 16)"
if [ "$CERT_MODE" = ca ]; then
	openssl x509 -req -in "$TMP/srv.csr" -CA "$S/ca/ca.crt" -CAkey "$S/ca/ca.key" -set_serial "$SERIAL" \
		-days "$CERT_DAYS" -extfile "$TMP/srv.ext" -out "$TMP/cert.pem" 2>/dev/null
	# Servers send their certificate plus any intermediate CAs (never the root):
	# if ca.crt is itself an intermediate, add it, then secrets/ca/chain.pem if present.
	if [ "$(openssl x509 -in "$S/ca/ca.crt" -noout -subject)" != "subject=$(openssl x509 -in "$S/ca/ca.crt" -noout -issuer | sed 's/^issuer=//')" ]; then
		cat "$S/ca/ca.crt" >> "$TMP/cert.pem"
		[ -f "$S/ca/chain.pem" ] && cat "$S/ca/chain.pem" >> "$TMP/cert.pem"
	fi
	ISSUER="the $NETWORK_NAME CA"
else
	openssl x509 -req -in "$TMP/srv.csr" -signkey "$KEY" -set_serial "$SERIAL" \
		-days "$CERT_DAYS" -extfile "$TMP/srv.ext" -out "$TMP/cert.pem" 2>/dev/null
	ISSUER="itself (self-signed)"
fi
mv "$TMP/cert.pem" "$S/tls/$ID.cert.pem"
echo "Issued secrets/tls/$ID.cert.pem for $HOST, signed by $ISSUER, valid $CERT_DAYS days"
echo "  SAN: $SANS"

case "$ID" in hub|sg[0-9]*) ./scripts/cert-fingerprints.sh "$ID" ;; esac
