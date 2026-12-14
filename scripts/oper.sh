#!/bin/sh
# oper.sh - grant and remove IRC operator roles (secrets/opers.conf)
#
#   scripts/oper.sh add <name> <role> [servers] [password]
#   scripts/oper.sh del <name>
#   scripts/oper.sh list
#   scripts/oper.sh apply              (re-applies the file to running servers)
#
# Roles:
#   netadmin     network administrator: everything, on every server
#   hubadmin     hub administrator: link / unlink their hub(s) and the servers
#                directly under them, kills and bans. servers = their hub ids
#   serveradmin  admin of their own server(s) only: link it to a hub, local
#                kills and K-lines. servers = their server ids
#   helper       sees oper information, WALLOPS; no routing, kills or bans
#   spamcom      a helper who can also act on spamming channels (Q SPAM)
#
# <name> is both the /oper login and, if registered with NS, the nick that gets
# the matching services rights (netadmin = Services Administrator, hubadmin =
# Services Operator, serveradmin / helper = Helper, spamcom = Spam-Com).
# Without a password one is generated and printed once. Passwords are stored
# as argon2 hashes. Changes are applied to running servers at once (rehash),
# without restarting anything.
set -eu
cd "$(dirname "$0")/.."
F=secrets/opers.conf
[ -d secrets ] || { echo "Run ./setup.sh first"; exit 1; }
set -a; ENVFILE="${GALAXYNET_ENV:-./.env}"; case "$ENVFILE" in /*|./*) ;; *) ENVFILE="./$ENVFILE" ;; esac; [ -f "$ENVFILE" ] && . "$ENVFILE"; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; . ./scripts/topology.sh; set +a

header() {
	[ -f "$F" ] && return
	cat > "$F" <<'H'
# IRC operators - managed with scripts/oper.sh (add / del / list / apply)
# name          role         servers          password (argon2 hash)
H
	chmod 600 "$F"
}

hash_pw() {
	out=$(docker run --rm --user ircd --entrypoint /opt/unrealircd/unrealircd galaxynet/unrealircd \
		mkpasswd argon2 "$1" 2>/dev/null | sed -n 's/^Encrypted password is: //p') || true
	if [ -n "$out" ]; then printf '%s' "$out"; else
		echo "warning: could not hash with the galaxynet/unrealircd image (build it first); storing the password as plain text" >&2
		printf '%s' "$1"
	fi
}

apply() {
	./scripts/reload.sh
}

case "${1:-}" in
	add)
		name="${2:?usage: oper.sh add <name> <role> [servers] [password]}"
		role="${3:?role: netadmin | hubadmin | serveradmin | helper | spamcom}"
		servers="${4:-*}"
		case "$role" in
			netadmin|helper|spamcom) servers="*" ;;
			hubadmin|serveradmin)
				[ "$servers" != "*" ] || { echo "$role needs server ids, for example: hub or sg1,sg2"; exit 1; }
				for id in $(topo_list "$servers"); do
					r=$(topo_role "$id")
					[ "$r" != none ] || { echo "unknown server id '$id' (HUBS: $HUBS, LEAVES: $LEAVES)"; exit 1; }
					[ "$role" != hubadmin ] || [ "$r" = hub ] || { echo "'$id' is not a hub"; exit 1; }
				done ;;
			*) echo "role must be netadmin, hubadmin, serveradmin, helper or spamcom"; exit 1 ;;
		esac
		case "$name" in *[!A-Za-z0-9_\[\]\{\}\\\|\^-]*|'') echo "invalid name '$name'"; exit 1 ;; esac
		pw="${5:-$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 16)}"
		header
		grep -v "^$name[[:space:]]" "$F" > "$F.tmp" || true
		printf '%-15s %-12s %-16s %s\n' "$name" "$role" "$servers" "$(hash_pw "$pw")" >> "$F.tmp"
		mv "$F.tmp" "$F"; chmod 600 "$F"
		echo "Granted $role to $name${servers:+ (servers: $servers)}."
		[ -n "${5:-}" ] || echo "  /oper $name $pw      (over SSL; shown only now)"
		apply ;;
	del)
		name="${2:?usage: oper.sh del <name>}"
		[ -f "$F" ] && grep -q "^$name[[:space:]]" "$F" || { echo "no oper '$name'"; exit 1; }
		grep -v "^$name[[:space:]]" "$F" > "$F.tmp"; mv "$F.tmp" "$F"; chmod 600 "$F"
		echo "Removed $name. (Anyone already opered stays opered until they reconnect: /KILL them if needed.)"
		apply ;;
	list)
		[ -f "$F" ] || { echo "no opers yet (the break-glass login is: /oper admin <OPER_PASSWORD>)"; exit 0; }
		awk '!/^#/ && NF { printf "%-15s %-12s %s\n", $1, $2, $3 }' "$F" ;;
	apply) apply ;;
	*) sed -n '2,25p' "$0"; exit 1 ;;
esac
