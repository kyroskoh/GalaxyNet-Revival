# topology.sh - the network's servers, from .env (sourced, POSIX sh)
#
#   HUBS=hub,hub2          hubs, in priority order: the first one that is up is
#                          the core, and other hubs link to it
#   LEAVES=sg1,sg2,us1     leaves (they take the users)
#
# Per server, with <ID> = the id in upper case (sg1 -> SG1, my-hub -> MY_HUB):
#   SERVER_<ID>_NAME       server name         default <id>.<NETWORK_DOMAIN>
#   SERVER_<ID>_ADDRESS    how others reach it default <id> (docker service name)
#   SERVER_<ID>_REGION     region tag (sg, us, eu, ...)   default none
#   SERVER_<ID>_LOCATION   where it is, for /LINKS and the website (Toronto)
#                          default NETWORK_LOCATION
#   SERVER_<ID>_SID        UnrealIRCd server id           default from the id
# In secrets/galaxynet.env:
#   <ID>_SPKIFP                    its certificate fingerprint (issue-cert.sh)
#   SERVER_<ID>_ADMIN_PASSWORD     password of its own admin (/oper serveradmin)
#
# To turn a leaf into a hub, move its id from LEAVES to HUBS.
# Older names still work: HUB_NAME / HUB_ADDRESS for id "hub",
# LEAF<n>_NAME / LEAF<n>_ADDRESS / LEAF<n>_ADMIN_PASSWORD for id "sg<n>".

: "${HUBS:=hub}"
: "${LEAVES:=sg1,sg2}"

topo_list() { echo "$1" | tr ',' ' '; }
topo_upper() { echo "$1" | tr 'abcdefghijklmnopqrstuvwxyz.-' 'ABCDEFGHIJKLMNOPQRSTUVWXYZ__'; }
topo_get() { eval "printf '%s' \"\${$1:-}\""; }
topo_hubs() { topo_list "$HUBS"; }
topo_leaves() { topo_list "$LEAVES"; }
topo_all() { echo "$(topo_hubs) $(topo_leaves)"; }

topo_in() { # topo_in <id> <list>
	for x in $(topo_list "$2"); do [ "$x" = "$1" ] && return 0; done
	return 1
}
topo_role() {
	if topo_in "$1" "$HUBS"; then echo hub
	elif topo_in "$1" "$LEAVES"; then echo leaf
	else echo none; fi
}

topo_legacy() { # topo_legacy <id> NAME|ADDRESS|ADMIN_PASSWORD
	case "$1" in
		hub) [ "$2" = ADMIN_PASSWORD ] || topo_get "HUB_$2" ;;
		sg[0-9]*) topo_get "LEAF${1#sg}_$2" ;;
	esac
}

topo_name() {
	v=$(topo_get "SERVER_$(topo_upper "$1")_NAME")
	[ -n "$v" ] || v=$(topo_legacy "$1" NAME)
	[ -n "$v" ] || v="$1.$NETWORK_DOMAIN"
	printf '%s' "$v"
}
topo_address() {
	# a server on this machine (LOCAL_SERVERS, from .env.local) is reached inside Docker
	case " $(echo "${LOCAL_SERVERS:-}" | tr ',' ' ') " in *" $1 "*) printf '%s' "$1"; return ;; esac
	v=$(topo_get "SERVER_$(topo_upper "$1")_ADDRESS")
	[ -n "$v" ] || v=$(topo_legacy "$1" ADDRESS)
	[ -n "$v" ] || v="$1"
	printf '%s' "$v"
}
topo_region() { topo_get "SERVER_$(topo_upper "$1")_REGION"; }
topo_fp() { topo_get "$(topo_upper "$1")_SPKIFP"; }
topo_admin_password() {
	v=$(topo_get "SERVER_$(topo_upper "$1")_ADMIN_PASSWORD")
	[ -n "$v" ] || v=$(topo_legacy "$1" ADMIN_PASSWORD)
	printf '%s' "$v"
}
topo_location() { v=$(topo_get "SERVER_$(topo_upper "$1")_LOCATION"); printf '%s' "${v:-$NETWORK_LOCATION}"; }
topo_sid() { # a stable SID ([0-9][0-9A-Z][0-9A-Z]) from the id, unless set
	v=$(topo_get "SERVER_$(topo_upper "$1")_SID")
	if [ -z "$v" ]; then
		n=$(printf '%s' "$1" | cksum | cut -d' ' -f1)
		c='0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ'
		a=$(( (n / 10) % 36 )); b=$(( (n / 360) % 36 ))
		v="$(( n % 10 ))$(printf '%s' "$c" | cut -c$((a + 1)))$(printf '%s' "$c" | cut -c$((b + 1)))"
	fi
	printf '%s' "$v"
}

# Checks ids, names and SIDs for clashes. Prints problems, returns 1 if any.
topo_check() {
	bad=0; seen_ids=""; seen_names=""; seen_sids=""
	for id in $(topo_all); do
		case " $seen_ids " in *" $id "*) echo "server id '$id' is in HUBS/LEAVES twice"; bad=1 ;; esac
		n=$(topo_name "$id"); s=$(topo_sid "$id")
		case " $seen_names " in *" $n "*) echo "server name $n is used twice"; bad=1 ;; esac
		case " $seen_sids " in *" $s "*) echo "SID $s ($id) clashes with another server: set SERVER_$(topo_upper "$id")_SID"; bad=1 ;; esac
		seen_ids="$seen_ids $id"; seen_names="$seen_names $n"; seen_sids="$seen_sids $s"
	done
	return $bad
}

# topo_oper_password <password>: the oper password for a generated config, as
# an argon2 hash (UnrealIRCd advises against plaintext ones). Hashed by
# UnrealIRCd itself, the password given on standard input; a value that is a
# hash already, or a machine without UnrealIRCd, gets the value unchanged.
topo_oper_password() {
	case "$1" in '$argon2'*|'$2'*|'$6$'*) printf '%s' "$1"; return ;; esac
	_u=${UNREALIRCD_BIN:-/opt/unrealircd/unrealircd}
	if [ -x "$_u" ]; then
		_h=$(printf '%s\n' "$1" | "$_u" mkpasswd argon2 2>/dev/null | sed -n 's/.*\(\$argon2[A-Za-z0-9$=,+\/.-]*\).*/\1/p' | tail -1)
		[ -n "$_h" ] && { printf '%s' "$_h"; return; }
	fi
	printf '%s' "$1"
}
