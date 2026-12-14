#!/bin/sh
# mail.sh - the SMTP relay services send their mails through.
#
#   scripts/mail.sh setup resend [re_... | --key re_...] [--apply]
#        Resend (smtp.resend.com, login "resend"): the API key given, or asked
#        for without showing it; writes MAIL_MODE and SMTP_* to
#        secrets/galaxynet.env.
#   scripts/mail.sh setup brevo|smtp2go|custom [--host H] [--port P] [--user U] [--tls on|off] [--apply]
#        the same for another relay (asks for what the options don't give).
#   scripts/mail.sh test <address>
#        sends a test mail the way services do, and says whether the relay took it.
#   scripts/mail.sh status
#        the settings in use (the key hidden).
#   scripts/mail.sh off [--apply]
#        stops sending mail (MAIL_MODE=off).
#
# The key: given on the command line (after the provider, or --key), from
# --key-file <file>, from SMTP_PASSWORD in the environment, or asked for on
# the terminal without showing it. A key on the command line lands in the
# shell's history and is briefly visible to other users (ps): start the line
# with a space (bash skips it with HISTCONTROL=ignorespace), or use the
# prompt or --key-file. The key is never printed, and stays in secrets/
# (mode 600), which is never committed. --apply restarts services (and services2, if it runs) so the new
# settings are used; without it, run: docker compose up -d services
set -eu
cd "$(dirname "$0")/.."
SECRETS=secrets/galaxynet.env
[ -f "$SECRETS" ] || { echo "No $SECRETS: run ./setup.sh first"; exit 1; }
die() { echo "mail.sh: $*" >&2; exit 1; }

setvar() { # setvar NAME VALUE: replace or add NAME=VALUE in secrets/galaxynet.env
	case "$2" in *"'"*|*"
"*) die "$1 can't contain a single quote or a line break" ;; esac
	v=$2
	case "$v" in *[!A-Za-z0-9_.@:/+=-]*) v="'$2'" ;; esac   # quoted when it has anything unusual
	tmp=$(mktemp "$SECRETS.XXXXXX")
	awk -v k="$1" -v line="$1=$v" 'BEGIN { done = 0 }
		index($0, k "=") == 1 { if (!done) print line; done = 1; next } { print }
		END { if (!done) print line }' "$SECRETS" > "$tmp"
	chmod 600 "$tmp"
	mv "$tmp" "$SECRETS"
}
getvar() { sed -n "s/^$1=//p" "$SECRETS" | tail -1 | sed "s/^'\(.*\)'\$/\1/"; }

services_running() { # which services container runs (services2 after a failover)
	command -v docker >/dev/null 2>&1 || return 0
	docker info >/dev/null 2>&1 || die "Docker is not running (or this user can't use it): start it, or run as root"
	docker compose ps --services --status running 2>/dev/null | grep -x 'services2\{0,1\}' || true
}
apply() {
	if command -v systemctl >/dev/null 2>&1 && systemctl is-active -q galaxynet-services@services 2>/dev/null; then
		for u in $(systemctl list-units --plain --no-legend 'galaxynet-services@*' | awk '{print $1}'); do systemctl restart "$u"; done
		echo "restarted the services units"
		return
	fi
	run=$(services_running)
	[ -n "$run" ] || { echo "services is not running here: the settings apply when it starts"; return; }
	# shellcheck disable=SC2086
	docker compose up -d --no-deps $run >/dev/null 2>&1
	sleep 5
	for s in $run; do
		echo "$s: $(docker compose logs --tail 200 "$s" 2>/dev/null | grep -o 'Mail: .*' | tail -1)"
	done
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
setup)
	provider="${1:-}"; [ $# -gt 0 ] && shift
	host=""; port=587; user=""; tls=on; keyfile=""; doapply=no; prefix=""
	case "$provider" in
		resend)  host=smtp.resend.com; user=resend; prefix=re_ ;;
		brevo)   host=smtp-relay.brevo.com ;;
		smtp2go) host=mail.smtp2go.com ;;
		custom) ;;
		*) die "setup resend | brevo | smtp2go | custom" ;;
	esac
	gaveuser=no; keyarg=""; gavekey=no
	while [ $# -gt 0 ]; do
		case "$1" in
			--host) host=$2; shift 2 ;;
			--port) port=$2; shift 2 ;;
			--user) user=$2; gaveuser=yes; shift 2 ;;
			--tls) tls=$2; shift 2 ;;
			--key-file) keyfile=$2; shift 2 ;;
			--apply) doapply=yes; shift ;;
			--key) [ $# -ge 2 ] || die "--key needs the key"; [ "$gavekey" = no ] || die "two keys given"
				keyarg=$2; gavekey=yes; shift 2 ;;
			-*) die "unknown option $1" ;;
			*) [ "$gavekey" = no ] || die "two keys given"; keyarg=$1; gavekey=yes; shift ;;
		esac
	done
	ask() { # ask <prompt>: a line from the terminal
		[ -t 0 ] || die "$1: give it as an option (not on a terminal)"
		printf '%s: ' "$1" >&2; read -r REPLY; printf '%s' "$REPLY"
	}
	[ -n "$host" ] || host=$(ask "SMTP host")
	if [ -z "$user" ] && [ "$gaveuser" = no ]; then user=$(ask "SMTP login (empty for none)"); fi
	case "$port" in *[!0-9]*|"") die "--port must be a number" ;; esac
	case "$port" in 465|2465) die "port $port uses TLS from the start, which is not supported here: use 587 (or 2587)" ;; esac
	case "$tls" in on|off) ;; *) die "--tls must be on or off" ;; esac

	# the key: the command line, a file, the environment, or the terminal (not echoed)
	if [ "$gavekey" = yes ]; then
		[ -z "$keyfile" ] || die "give the key once: on the command line or with --key-file"
		key=$keyarg
	elif [ -n "$keyfile" ]; then
		[ -f "$keyfile" ] || die "no file $keyfile"
		key=$(head -n 1 "$keyfile" | tr -d '\r\n')
	elif [ -n "${SMTP_PASSWORD:-}" ]; then
		key=$SMTP_PASSWORD
	elif [ -z "$user" ]; then
		key=""
	elif [ -t 0 ]; then
		label="SMTP key"; [ "$provider" = resend ] && label="Resend API key (re_...)"
		printf '%s (not shown): ' "$label" >&2
		stty -echo; trap 'stty echo' EXIT INT TERM
		read -r key
		stty echo; trap - EXIT INT TERM; echo >&2
	else
		read -r key
	fi
	key=$(printf '%s' "$key" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')   # trim the ends only
	[ -n "$key" ] || [ -z "$user" ] || die "no key given: nothing changed"
	if [ -n "$prefix" ]; then
		case "$key" in "$prefix"*) ;; *) die "a Resend API key starts with $prefix: nothing changed" ;; esac
	fi

	setvar MAIL_MODE smtp
	setvar SMTP_HOST "$host"
	setvar SMTP_PORT "$port"
	setvar SMTP_TLS "$tls"
	setvar SMTP_USER "$user"
	setvar SMTP_PASSWORD "$key"
	echo "Mail settings saved in $SECRETS: $host:$port, login ${user:-none}, TLS $tls, key ${key:+set (${#key} characters)}"
	from=$(set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; . ./scripts/network-defaults.sh; printf '%s' "$MAIL_FROM")
	echo "Mails come from $from (MAIL_FROM): its domain, ${from#*@}, must be verified at the relay."
	if [ "$doapply" = yes ]; then apply; else echo "Use them now: docker compose up -d services   (or: scripts/mail.sh setup ... --apply)"; fi
	echo "Then: scripts/mail.sh test you@example.com" ;;
off)
	setvar MAIL_MODE off
	echo "MAIL_MODE=off: services send no mail"
	[ "${1:-}" = --apply ] && apply ;;
status)
	key=$(getvar SMTP_PASSWORD)
	echo "MAIL_MODE=$(getvar MAIL_MODE)"
	echo "SMTP_HOST=$(getvar SMTP_HOST)  SMTP_PORT=$(getvar SMTP_PORT)  SMTP_TLS=$(getvar SMTP_TLS)"
	echo "SMTP_USER=$(getvar SMTP_USER)  SMTP_PASSWORD=${key:+set (${#key} characters)}"
	run=$(services_running)
	for s in $run; do echo "$s says: $(docker compose logs --tail 200 "$s" 2>/dev/null | grep -o 'Mail: .*' | tail -1)"; done ;;
test)
	to="${1:-}"
	case "$to" in *@*.*) ;; *) die "test <address>: an address to send the test mail to" ;; esac
	set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; . "$SECRETS"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; set +a
	[ "$MAIL_MODE" = smtp ] || die "MAIL_MODE is $MAIL_MODE: set up a relay first (scripts/mail.sh setup resend)"
	msg=$(printf 'From: %s <%s>\nTo: %s\nSubject: %s mail test\nDate: %s\nContent-Type: text/plain; charset=utf-8\n\nThis is a test from %s services: mail works.\nSent by scripts/mail.sh at %s.\n.\n' \
		"$NETWORK_NAME" "$MAIL_FROM" "$to" "$NETWORK_NAME" "$(date -R)" "$NETWORK_NAME" "$(date -u '+%Y-%m-%d %H:%M UTC')")
	run=$(services_running | head -1)
	if [ -n "$run" ]; then
		out=$(printf '%s\n' "$msg" | docker compose exec -T "$run" /usr/local/bin/galaxynet-sendmail 2>&1) && ok=yes || ok=no
	elif [ -x /usr/local/bin/galaxynet-sendmail ] && [ -f /opt/anope/conf/msmtprc ]; then
		out=$(printf '%s\n' "$msg" | MAIL_MODE=smtp /usr/local/bin/galaxynet-sendmail 2>&1) && ok=yes || ok=no
	else
		die "services is not running here: start it first"
	fi
	if [ $ok = yes ]; then
		echo "The relay ($SMTP_HOST) took the test mail for $to, from $MAIL_FROM."
		echo "Check that inbox (and the spam folder), and the relay's log."
		exit 0
	fi
	echo "The relay ($SMTP_HOST) did not take the test mail:"
	printf '%s\n' "$out" | sed 's/^/  /' | tail -n 6
	case "$out" in
		*"locate host"*|*"resolve"*|*"connect"*|*"timed out"*|*"etwork is unreachable"*)
			echo "  The relay could not be reached: no internet or DNS here, a firewall, or port $SMTP_PORT blocked (try 2587)." ;;
		*uthentica*|*" 535"*|*"nvalid username"*|*"nvalid API"*)
			echo "  The login failed: check the login and the key (scripts/mail.sh setup ... again)." ;;
		*"not verified"*|*" 550"*|*" 553"*|*" 554"*)
			echo "  The relay refused the mail: is $MAIL_FROM on a domain verified there?" ;;
	esac
	exit 1 ;;
*)
	sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
