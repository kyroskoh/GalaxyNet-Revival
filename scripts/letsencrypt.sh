#!/bin/sh
# letsencrypt.sh - certificates from Let's Encrypt (or any ACME CA) for the
# servers, with the DNS-01 challenge. Needs CERT_MODE=acme (or external) in .env.
#
#   scripts/letsencrypt.sh renew [--force] [id ...]
#        issues or renews every certificate that is due: ACME_SERVERS, or the
#        ids given. Run it from cron (see "cron" below); --force renews now.
#   scripts/letsencrypt.sh issue [--new-key] <id> [name ...]
#        issues a certificate now. For an id that is not a server (webchat,
#        www, ...) give its names; renew finds them in the certificate later.
#        --new-key replaces the key: the server's fingerprint changes.
#   scripts/letsencrypt.sh status [id ...]
#        every certificate, its issuer, names and when it renews. Exit code:
#        0 all fine, 1 one is past its renewal time, 2 one has expired.
#   scripts/letsencrypt.sh revoke <id>
#        revokes the certificate (its key was exposed); then issue --new-key.
#   scripts/letsencrypt.sh cron
#        prints a crontab line that runs renew twice a day.
#
# How it works, and the edge cases it handles:
#   - Each server keeps its OWN key (secrets/tls/<id>.key.pem): the certificate
#     is requested for that key, so the fingerprint the hubs pin (spkifp) stays
#     the same on every renewal. Two servers with the same key are refused:
#     the hubs could not tell them apart.
#   - Names: the server's name, IRC_HOSTNAME for leaves, *.NETWORK_DOMAIN with
#     CERT_WILDCARD=yes, CERT_EXTRA_SANS. IP addresses and private names
#     (.local, .lan, ...) can't be in a public certificate and are left out.
#   - DNS-01 only: irc.<domain> points at several leaves, so a web challenge
#     could reach the wrong one. ACME_DNS names the acme.sh DNS API; its
#     credentials go in ACME_HOME/dns.env, your own hooks in ACME_HOME/dnsapi/.
#   - Renewal when a third of the lifetime is left (or ACME_RENEW_DAYS), so
#     90-day, 45-day and 6-day certificates all renew in time; also when the
#     names, the key, the CA or the issuer (a self-signed placeholder) changed.
#   - After a failure, the next runs wait ACME_RETRY_WAIT before trying that
#     certificate again, to stay under the CA's limit on failed validations.
#   - A new certificate is checked (matches the key, has every name and a
#     chain) before it replaces the old one; the old one is kept as .prev.
#     A server running here reloads it, and if it then does not present the new
#     certificate, the old one is put back.
#   - One run at a time (a lock); the acme.sh client is a pinned, checked copy.
set -euf   # -f: names like *.example.org must never expand to file names
cd "$(dirname "$0")/.."
set -a
ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac; [ -f "$ENVFILE" ] && . "$ENVFILE"; [ -f ./.env.local ] && . ./.env.local
. ./scripts/network-defaults.sh
. ./scripts/topology.sh
set +a

ACME_SH_TAG=v3.1.8
ACME_SH_COMMIT=b97f768379c96213161ff2f8d2ae8a67dbf0411b
S=secrets
AH="${ACME_HOME:-$S/acme}"
TLS="$S/tls"
FP_PORT=7000          # every server listens here with TLS (the server port)

say() { printf '%s\n' "$*"; }
die() { printf 'letsencrypt.sh: %s\n' "$*" >&2; exit 1; }
seconds() { # 90 | 30m | 12h | 2d -> seconds
	case "$1" in
		*d) echo $(( ${1%d} * 86400 )) ;; *h) echo $(( ${1%h} * 3600 )) ;;
		*m) echo $(( ${1%m} * 60 )) ;; *s) echo "${1%s}" ;; *) echo "$1" ;;
	esac
}
epoch() { date -d "$1" +%s 2>/dev/null || die "this needs GNU date (date -d)"; }
now() { date +%s; }
when() { date -u -d "@$1" '+%Y-%m-%d %H:%M UTC'; }
spkifp() { openssl pkey -in "$1" -pubout -outform DER 2>/dev/null | openssl dgst -sha256 -binary | base64; }
cert_spkifp() { openssl x509 -in "$1" -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256 -binary | base64; }
cert_names() { # the DNS names in a certificate, sorted, one per line
	openssl x509 -in "$1" -noout -ext subjectAltName 2>/dev/null | tail -n +2 | tr ',' '\n' \
		| sed -n 's/^ *DNS://p' | tr 'A-Z' 'a-z' | sort -u
}
self_signed() { [ "$(openssl x509 -in "$1" -noout -subject | sed 's/^subject=//')" = "$(openssl x509 -in "$1" -noout -issuer | sed 's/^issuer=//')" ]; }

# ---------------------------------------------------------------- checks
command -v openssl >/dev/null || die "openssl is needed"
CMD="${1:-}"; [ $# -gt 0 ] && shift
case "$CMD" in
	renew|issue|status|revoke|cron) ;;
	*) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac

if [ "$CMD" = cron ]; then
	say "# GalaxyNet: renew certificates twice a day (a random minute, so not every network asks at once)"
	say "$(( $(od -An -N1 -tu1 /dev/urandom) % 60 )) 3,15 * * * cd $(pwd) && ./scripts/letsencrypt.sh renew >> $AH/renew.log 2>&1"
	exit 0
fi

# servers' certificates need CERT_MODE=acme (or setup.sh and issue-cert.sh would
# overwrite them); others, like the web chat's, are this script's alone
SERVERS_ACME=yes
case "$CERT_MODE" in
	acme|external) ;;
	*) SERVERS_ACME=no
	   _id=""; for _a in "$@"; do case "$_a" in -*) ;; *) _id=$_a; break ;; esac; done
	   if [ -n "$_id" ] && [ "$(topo_role "$_id")" != none ]; then
	       die "set CERT_MODE=acme in .env first (it is $CERT_MODE): setup.sh and issue-cert.sh would otherwise overwrite the certificate of server $_id"
	   fi
	   [ -n "$_id" ] || [ "$CMD" = renew ] || [ "$CMD" = status ] || die "set CERT_MODE=acme in .env first (it is $CERT_MODE), or name a certificate that is not a server's (issue webchat chat.$NETWORK_DOMAIN)" ;;
esac
case "$AH" in *" "*) die "ACME_HOME can't contain spaces (acme.sh does not support it): set ACME_HOME in .env" ;; esac
case "$(pwd)" in *" "*) [ -n "${ACME_HOME:-}" ] || die "this folder's path has a space, which acme.sh does not support: set ACME_HOME to a path without one" ;; esac
mkdir -p "$AH/state" "$AH/dnsapi" "$TLS"
chmod 700 "$S" "$AH" 2>/dev/null || true

# the CA: a name acme.sh knows, or a directory URL
case "${ACME_SERVER:-letsencrypt}" in
	letsencrypt|"") SRV=https://acme-v02.api.letsencrypt.org/directory ;;
	letsencrypt_test|staging) SRV=https://acme-staging-v02.api.letsencrypt.org/directory ;;
	zerossl) SRV=https://acme.zerossl.com/v2/DV90 ;;
	https://*) SRV="$ACME_SERVER" ;;
	*) die "ACME_SERVER must be letsencrypt, letsencrypt_test, zerossl or an https:// directory URL (is: $ACME_SERVER)" ;;
esac
SRV_TAG=$(printf '%s' "$SRV" | openssl dgst -sha256 | awk '{print substr($NF,1,12)}')

# one run at a time
LOCK="$AH/lock"
if ! mkdir "$LOCK" 2>/dev/null; then
	pid=$(cat "$LOCK/pid" 2>/dev/null || echo 0)
	if [ "$pid" -gt 0 ] && kill -0 "$pid" 2>/dev/null; then die "another run (pid $pid) is in progress"; fi
	say "removing a stale lock (pid $pid is gone)"
	rm -rf "$LOCK"; mkdir "$LOCK"
fi
echo $$ > "$LOCK/pid"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP" "$LOCK"' EXIT INT TERM

# ---------------------------------------------------------------- acme.sh
ACME=""
acme_client() {
	[ -n "$ACME" ] && return 0
	if [ -n "${ACME_SH:-}" ]; then
		[ -x "$ACME_SH" ] || die "ACME_SH=$ACME_SH is not an executable acme.sh"
		ACME="$ACME_SH"; CLIENT=$(dirname "$ACME_SH")
	else
		CLIENT="$AH/client"
		if [ ! -x "$CLIENT/acme.sh" ] || [ "$(git -C "$CLIENT" rev-parse HEAD 2>/dev/null)" != "$ACME_SH_COMMIT" ]; then
			command -v git >/dev/null || die "git is needed to fetch acme.sh (or set ACME_SH to an installed acme.sh)"
			say "fetching acme.sh $ACME_SH_TAG"
			rm -rf "$CLIENT"
			git -c advice.detachedHead=false clone -q --depth 1 -b "$ACME_SH_TAG" https://github.com/acmesh-official/acme.sh.git "$CLIENT" \
				|| die "could not fetch acme.sh from GitHub"
			[ "$(git -C "$CLIENT" rev-parse HEAD)" = "$ACME_SH_COMMIT" ] \
				|| { rm -rf "$CLIENT"; die "acme.sh $ACME_SH_TAG is not the expected commit: refusing to run it"; }
		fi
		ACME="$CLIENT/acme.sh"
	fi
	command -v curl >/dev/null || command -v wget >/dev/null || die "acme.sh needs curl or wget"
	# your own DNS hooks (acme.sh dnsapi format) in ACME_HOME/dnsapi/
	set +f; hooks=$(ls "$AH"/dnsapi/dns_*.sh 2>/dev/null || true); set -f
	for h in $hooks; do cp "$h" "$CLIENT/dnsapi/"; done
	# DNS API credentials, as acme.sh's variables (CF_Token=..., ...)
	if [ -f "$AH/dns.env" ]; then
		case "$(stat -c %a "$AH/dns.env")" in 600|400) ;; *) chmod 600 "$AH/dns.env"; say "made $AH/dns.env private (mode 600)" ;; esac
		set -a; . "$AH/dns.env"; set +a
	fi
	[ -n "${ACME_DNS:-}" ] || die "set ACME_DNS in .env to your DNS provider's acme.sh API (dns_cf, dns_aws, ...): see docs/LETSENCRYPT.md"
	[ -f "$CLIENT/dnsapi/$ACME_DNS.sh" ] || die "ACME_DNS=$ACME_DNS: no $ACME_DNS.sh in acme.sh's dnsapi/ or in $AH/dnsapi/"
}
acme() { # acme.sh with this network's home, CA and settings
	"$ACME" --home "$CLIENT" --config-home "$AH" --server "$SRV" \
		${ACME_CA_BUNDLE:+--ca-bundle "$ACME_CA_BUNDLE"} "$@"
}

# ---------------------------------------------------------------- names
private_name() {
	case "$1" in
		*.local|*.lan|*.internal|*.home|*.home.arpa|*.corp|*.localdomain|*.localhost|localhost|*.test|*.invalid|*.example|*.onion) return 0 ;;
		*.*) return 1 ;;
		*) return 0 ;;   # no dot: not a public name
	esac
}
NAMES=""
add_name() {
	for n in $(echo "$1" | tr ',' ' '); do
		n=$(echo "${n#DNS:}" | tr 'A-Z' 'a-z')
		case "$n" in ip:*|*:*) say "  leaving out ${n#ip:}: IP addresses are not in these certificates"; continue ;; esac
		[ -n "$(echo "$n" | tr -d '0-9.')" ] || { say "  leaving out $n: IP addresses are not in these certificates"; continue; }
		bad=no
		case "$n" in '*.'*) case "${n#\*.}" in *'*'*) bad=yes ;; esac ;; *'*'*) bad=yes ;; esac
		[ $bad = no ] || { say "  leaving out $n: a wildcard must be *.<domain>"; continue; }
		if private_name "${n#\*.}"; then say "  leaving out $n: not a public name, so no public CA can certify it"; continue; fi
		case " $NAMES " in *" $n "*) ;; *) NAMES="${NAMES:+$NAMES }$n" ;; esac
	done
}
wanted_names() { # wanted_names <id> [names from the command line]
	id=$1; shift; NAMES=""
	if [ "$(topo_role "$id")" != none ]; then
		add_name "$(topo_name "$id")"
		[ "$(topo_role "$id")" = leaf ] && add_name "$IRC_HOSTNAME"
		[ "$CERT_WILDCARD" = yes ] && add_name "*.$NETWORK_DOMAIN,$NETWORK_DOMAIN"
		[ -n "$CERT_EXTRA_SANS" ] && add_name "$CERT_EXTRA_SANS"
	elif [ $# -gt 0 ]; then
		for n in "$@"; do add_name "$n"; done
	elif [ -f "$TLS/$id.cert.pem" ]; then
		for n in $(cert_names "$TLS/$id.cert.pem"); do add_name "$n"; done
	else
		die "$id is not a server in HUBS / LEAVES: give its names (issue $id webchat.$NETWORK_DOMAIN)"
	fi
	[ -n "$NAMES" ] || die "$id: no public name left to certify"
	[ "$(echo $NAMES | wc -w)" -le 100 ] || die "$id: more than 100 names (the CA's limit)"
}

# ---------------------------------------------------------------- keys
newkey() {
	if [ "$CERT_KEY_TYPE" = rsa ]; then openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$1" 2>/dev/null
	else openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 -out "$1" 2>/dev/null; fi
	chmod 600 "$1"
}
check_key() { # a key the CA accepts: EC P-256/P-384, or RSA 2048-4096
	_kt=$(openssl pkey -in "$1" -noout -text 2>/dev/null | head -1)
	case "$_kt" in
		*"Private-Key: (256 bit"*|*"Private-Key: (384 bit"*) openssl pkey -in "$1" -noout -text | grep -q "NIST CURVE\|prime256v1\|secp384r1" && return 0 ;;
		*"Private-Key: (2048 bit"*|*"Private-Key: (3072 bit"*|*"Private-Key: (4096 bit"*) openssl pkey -in "$1" -noout -text | grep -q "^modulus" && return 0 ;;
	esac
	die "$1: the CA accepts EC P-256 / P-384 or RSA 2048-4096 keys only (this is: ${_kt:-unreadable}). Use issue --new-key."
}
check_unique_key() { # no other certificate here may share this key
	# (shell variables are global: helpers use _-prefixed names of their own)
	_ufp=$(spkifp "$2")
	[ -n "$_ufp" ] || die "$2: unreadable key"
	set +f; _ukeys=$(ls "$TLS"/*.key.pem 2>/dev/null || true); set -f
	for _uk in $_ukeys; do
		_uo=$(basename "$_uk" .key.pem)
		[ "$_uo" = "$1" ] && continue
		[ "$(spkifp "$_uk")" = "$_ufp" ] && die "$1 and $_uo have the same key: the hubs would not tell them apart. Give $1 its own: issue --new-key $1"
	done
	return 0
}

# ---------------------------------------------------------------- reload
running_here() { # docker | systemd | "" (not on this machine)
	if command -v systemctl >/dev/null 2>&1 && systemctl is-active -q "galaxynet-ircd@$1" 2>/dev/null; then echo systemd; return; fi
	if command -v docker >/dev/null 2>&1 && docker compose ps --services --status running 2>/dev/null | grep -qx "$1"; then echo docker; return; fi
	echo ""
}
served_fp() { # the fingerprint of the certificate the server presents
	case "$2" in
		docker) docker compose exec -T "$1" sh -c "openssl s_client -connect 127.0.0.1:$FP_PORT </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256" ;;
		systemd) openssl s_client -connect "127.0.0.1:$FP_PORT" </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256 ;;
	esac 2>/dev/null | cut -d= -f2
}
reload_one() {
	case "$2" in
		docker) docker compose exec -T "$1" /galaxynet/scripts/regen.sh >/dev/null ;;
		systemd) systemctl reload "galaxynet-ircd@$1" ;;
	esac
}
apply() { # apply <id> <key changed: yes|no>
	_aid=$1; _ahow=$(running_here "$_aid")
	if [ "$(topo_role "$_aid")" = none ]; then say "  $_aid is not an IRC server: give its service $TLS/$_aid.cert.pem and .key.pem"; return 0; fi
	if [ "$2" = yes ]; then
		./scripts/cert-fingerprints.sh "$_aid" >/dev/null
		say "  the key changed: $(topo_upper "$_aid")_SPKIFP in $S/galaxynet.env is updated"
		say "  servers on OTHER machines pin the old fingerprint: copy $S/galaxynet.env there and run scripts/reload.sh"
		[ -n "$_ahow" ] && ./scripts/reload.sh >/dev/null && say "  reloaded the servers here, so the hubs here pin the new one"
	fi
	if [ -z "$_ahow" ]; then say "  $_aid does not run here: it uses the new certificate when it (re)starts here"; return 0; fi
	reload_one "$_aid" "$_ahow" || say "  WARNING: reloading $_aid failed"
	_awant=$(openssl x509 -in "$TLS/$_aid.cert.pem" -noout -fingerprint -sha256 | cut -d= -f2)
	_ai=0; _agot=""
	while [ $_ai -lt 10 ]; do _agot=$(served_fp "$_aid" "$_ahow"); [ "$_agot" = "$_awant" ] && break; _ai=$((_ai + 1)); sleep 1; done
	if [ "$_agot" = "$_awant" ]; then say "  $_aid presents the new certificate"; return 0; fi
	say "  ERROR: $_aid does not present the new certificate after a reload: putting the old one back"
	cp "$TLS/$_aid.cert.pem.prev" "$TLS/$_aid.cert.pem"
	[ -f "$TLS/$_aid.key.pem.prev" ] && [ "$2" = yes ] && cp "$TLS/$_aid.key.pem.prev" "$TLS/$_aid.key.pem" && ./scripts/cert-fingerprints.sh "$_aid" >/dev/null
	reload_one "$_aid" "$_ahow" || true
	return 1
}

# ---------------------------------------------------------------- issue one
lifetime_left() { # prints "<seconds left> <renew window seconds>"
	_lnb=$(epoch "$(openssl x509 -in "$1" -noout -startdate | cut -d= -f2)")
	_lna=$(epoch "$(openssl x509 -in "$1" -noout -enddate | cut -d= -f2)")
	if [ -n "${ACME_RENEW_DAYS:-}" ]; then _lw=$((ACME_RENEW_DAYS * 86400)); else _lw=$(((_lna - _lnb) / 3)); fi
	echo "$((_lna - $(now))) $_lw"
}
due() { # due <id>: prints why it is due, or nothing
	_dc="$TLS/$1.cert.pem"; _dk="$TLS/$1.key.pem"
	[ -f "$_dc" ] || { echo "no certificate yet"; return; }
	[ -f "$_dk" ] || { echo "no key yet"; return; }
	[ "$(cert_spkifp "$_dc")" = "$(spkifp "$_dk")" ] || { echo "the certificate is not for this key"; return; }
	self_signed "$_dc" && { echo "it is self-signed"; return; }
	[ "$(cert_names "$_dc" | tr '\n' ' ' | sed 's/ $//')" = "$(echo $NAMES | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')" ] \
		|| { echo "the names changed"; return; }
	if [ -f "$AH/state/$1.ca" ] && [ "$(cat "$AH/state/$1.ca")" != "$SRV_TAG" ]; then echo "ACME_SERVER changed"; return; fi
	set -- $(lifetime_left "$_dc")
	[ "$1" -le "$2" ] && { echo "renewal time ($(( $1 / 86400 )) days left)"; return; }
	return 0
}
issue_one() { # issue_one <id> <force: yes|no> <new key: yes|no>
	id=$1; force=$2; newk=$3
	c="$TLS/$id.cert.pem"; k="$TLS/$id.key.pem"
	why=$(due "$id")
	[ "$force" = yes ] && why="${why:-asked to (--force)}"
	[ "$newk" = yes ] && why="a new key"
	if [ -z "$why" ]; then
		set -- $(lifetime_left "$c")
		say "$id: fine until $(when $(( $(now) + $1 ))), renews from $(when $(( $(now) + $1 - $2 )))"
		return 0
	fi
	if [ "$force" = no ] && [ -f "$AH/state/$id.failed" ]; then
		next=$(( $(cat "$AH/state/$id.failed") + $(seconds "${ACME_RETRY_WAIT:-1h}") ))
		if [ "$(now)" -lt "$next" ]; then say "$id: the last try failed; waiting until $(when "$next") (or use --force)"; return 1; fi
	fi
	say "$id: requesting a certificate ($why) for: $NAMES"
	acme_client
	# the key: the server's own (kept), or a new one with --new-key
	key="$k"
	if [ "$newk" = yes ] || [ ! -f "$k" ]; then key="$TMP/$id.key.pem"; newkey "$key"; fi
	check_key "$key"
	check_unique_key "$id" "$key"
	cn=$(echo "$NAMES" | awk '{print $1}'); [ ${#cn} -le 64 ] || cn=""
	san=$(echo "$NAMES" | sed 's/^/DNS:/; s/ /,DNS:/g')
	openssl req -new -key "$key" -subj "/${cn:+CN=$cn}" -addext "subjectAltName=$san" -out "$TMP/$id.csr" 2>/dev/null \
		|| die "$id: could not make the certificate request"
	log="$AH/state/$id.log"
	rm -f "$TMP/$id.fullchain.pem"
	if ! acme --signcsr --csr "$TMP/$id.csr" --dns "$ACME_DNS" --force \
		${ACME_EMAIL:+--accountemail "$ACME_EMAIL"} ${ACME_DNS_SLEEP:+--dnssleep "$ACME_DNS_SLEEP"} \
		${ACME_CHALLENGE_ALIAS:+--challenge-alias "$ACME_CHALLENGE_ALIAS"} ${ACME_PROFILE:+--cert-profile "$ACME_PROFILE"} \
		--fullchain-file "$TMP/$id.fullchain.pem" > "$log" 2>&1 || [ ! -s "$TMP/$id.fullchain.pem" ]; then
		now > "$AH/state/$id.failed"
		say "$id: FAILED. The last lines of $log:"
		grep -v '^\s*$' "$log" | tail -n 8 | sed 's/^/    /'
		if grep -qi "rateLimited\|too many" "$log"; then say "  The CA's rate limit: wait as the message says. Test with ACME_SERVER=letsencrypt_test."
		elif grep -qi "caa" "$log"; then say "  A CAA record on the domain does not allow this CA: add 0 issue \"letsencrypt.org\" (or your CA)."
		elif grep -qi "unauthorized\|NXDOMAIN\|incorrect TXT\|No TXT record\|dns problem" "$log"; then
			say "  The CA did not see the TXT record: check ACME_DNS and $AH/dns.env, and DNS propagation (ACME_DNS_SLEEP)."
			say "  With ACME_CHALLENGE_ALIAS, _acme-challenge.<name> must be a CNAME to _acme-challenge.${ACME_CHALLENGE_ALIAS}."
		fi
		say "  Next automatic try after ACME_RETRY_WAIT (${ACME_RETRY_WAIT:-1h})."
		return 1
	fi
	new="$TMP/$id.fullchain.pem"
	# check it before it replaces anything
	[ "$(cert_spkifp "$new")" = "$(spkifp "$key")" ] || { say "$id: ERROR: the CA's certificate is not for this key"; return 1; }
	for n in $NAMES; do cert_names "$new" | grep -qxF "$n" || { say "$id: ERROR: the certificate lacks $n"; return 1; }; done
	[ "$(grep -c 'BEGIN CERTIFICATE' "$new")" -ge 2 ] || { say "$id: ERROR: no intermediate chain in the CA's answer"; return 1; }
	openssl x509 -in "$new" -noout -checkend 0 >/dev/null || { say "$id: ERROR: the new certificate is already expired (is the clock right?)"; return 1; }
	# install: the old pair stays as .prev
	[ -f "$c" ] && cp -p "$c" "$c.prev"
	[ -f "$k" ] && cp -p "$k" "$k.prev"
	cp "$new" "$c.new" && chmod 644 "$c.new" && mv "$c.new" "$c"
	changed=no
	if [ "$key" != "$k" ]; then
		[ -f "$k" ] && [ "$(spkifp "$k")" = "$(spkifp "$key")" ] || changed=yes
		cp "$key" "$k.new" && chmod 600 "$k.new" && mv "$k.new" "$k"
	fi
	rm -f "$AH/state/$id.failed"
	echo "$SRV_TAG" > "$AH/state/$id.ca"
	echo "$NAMES" | awk '{print $1}' > "$AH/state/$id.main"   # acme.sh files it under its first name
	say "$id: new certificate from $(openssl x509 -in "$c" -noout -issuer | sed 's/^issuer=//'), until $(openssl x509 -in "$c" -noout -enddate | cut -d= -f2)"
	apply "$id" "$changed"
}

# ---------------------------------------------------------------- commands
ids_for() { # the ids to work on: arguments, ACME_SERVERS, or the leaves running here (and the web chat)
	if [ $# -gt 0 ]; then echo "$*"; return; fi
	l=""
	if [ "$SERVERS_ACME" = yes ]; then
		case "${ACME_SERVERS:-local}" in
			local) for id in $(topo_leaves); do [ -n "$(running_here "$id")" ] && l="$l $id"; done ;;
			*) l=$(echo "$ACME_SERVERS" | tr ',' ' ') ;;
		esac
	fi
	# the web chat's certificate, once issued, when the web chat runs here
	if [ "${WEBCHAT_HERE:-no}" = yes ] && [ -s "$TLS/webchat.cert.pem" ] && ! self_signed "$TLS/webchat.cert.pem"; then l="$l webchat"; fi
	[ -n "$l" ] || die "nothing to renew here: name the ids (renew sg1 sg2), set ACME_SERVERS, or issue one (issue webchat chat.$NETWORK_DOMAIN)"
	echo $l
}

rc=0
case "$CMD" in
renew)
	force=no; [ "${1:-}" = --force ] && { force=yes; shift; }
	for id in $(ids_for "$@"); do
		wanted_names "$id"
		issue_one "$id" "$force" no || rc=1
	done ;;
issue)
	newk=no; [ "${1:-}" = --new-key ] && { newk=yes; shift; }
	id="${1:?usage: letsencrypt.sh issue [--new-key] <id> [name ...]}"; shift
	wanted_names "$id" "$@"
	issue_one "$id" yes "$newk" || rc=1 ;;
status)
	for id in $(ids_for "$@"); do
		c="$TLS/$id.cert.pem"
		[ -f "$c" ] || { say "$id: no certificate"; rc=2; continue; }
		wanted_names "$id" >/dev/null
		set -- $(lifetime_left "$c")
		left=$1; win=$2
		say "$id: $(openssl x509 -in "$c" -noout -issuer | sed 's/^issuer=//')"
		say "     names: $(cert_names "$c" | tr '\n' ' ')"
		if [ "$left" -le 0 ]; then say "     EXPIRED on $(when $(( $(now) + left )))"; rc=2
		else
			why=$(due "$id")
			say "     until $(when $(( $(now) + left ))) ($(( left / 86400 )) days)${why:+ - due: $why}"
			[ -n "$why" ] && [ $rc -lt 1 ] && rc=1
		fi
		[ -f "$AH/state/$id.failed" ] && say "     the last try failed at $(when "$(cat "$AH/state/$id.failed")"): see $AH/state/$id.log"
	done ;;
revoke)
	id="${1:?usage: letsencrypt.sh revoke <id>}"
	[ -f "$TLS/$id.cert.pem" ] || die "$id: no certificate"
	self_signed "$TLS/$id.cert.pem" && die "$id: the certificate is self-signed: nothing to revoke"
	acme_client
	[ -f "$AH/state/$id.main" ] || die "$id: this certificate was not issued by letsencrypt.sh here (ACME_HOME=$AH)"
	main=$(cat "$AH/state/$id.main")
	ecc=""; openssl x509 -in "$TLS/$id.cert.pem" -noout -text | grep -q "id-ecPublicKey" && ecc=--ecc
	[ -d "$AH/$main${ecc:+_ecc}" ] || die "$id: acme.sh has no record of $main in $AH"
	# the one in use (it may be newer than acme.sh's copy): the certificate alone, without its chain
	openssl x509 -in "$TLS/$id.cert.pem" -out "$AH/$main${ecc:+_ecc}/$main.cer"
	acme --revoke --domain "$main" $ecc > "$AH/state/$id.log" 2>&1 || { tail -n 5 "$AH/state/$id.log"; die "$id: revoking failed"; }
	say "$id: revoked. Now give it a new key and certificate: scripts/letsencrypt.sh issue --new-key $id" ;;
esac
exit $rc
