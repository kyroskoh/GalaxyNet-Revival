#!/bin/sh
# gen-unreal-motd.sh <id> - writes the MOTD of one server to stdout, from
# unrealircd/conf/motd/ (<id>.motd, else hub.motd or leaf.motd, else default.motd), with the
# {PLACEHOLDERS} filled in from .env, a GeoIP lookup (the location) and the
# website's web/src/data/opers.json (the opers); the list is at the top of default.motd.
# Lines starting with ## are left out, and so is a line whose placeholder is empty.
# regen.sh writes the result to the server's ircd.motd.
set -eu
id=${1:?usage: gen-unreal-motd.sh <id>}
here=$(cd "$(dirname "$0")" && pwd)
. "$here/network-defaults.sh"
. "$here/topology.sh"
G=${GALAXYNET_CONF:-/galaxynet/conf}
[ -d "$G/motd" ] || G="$here/../unrealircd/conf"
# the first there of: <id>.motd (one server), hub.motd or leaf.motd (by role), default.motd
for t in "$G/motd/$id.motd" "$G/motd/$(topo_role "$id").motd" "$G/motd/default.motd"; do [ -f "$t" ] && break; done
[ -f "$t" ] || { echo "gen-unreal-motd.sh: no $t" >&2; exit 1; }
role=$(topo_role "$id"); role="$(printf '%s' "$role" | cut -c1 | tr a-z A-Z)$(printf '%s' "$role" | cut -c2-)"
# the location: GeoIP of this machine (MOTD_LOCATION=geoip), else SERVER_<ID>_LOCATION;
# the opers and channels: the website's web/src/data/opers.json and channels.json
M_SERVER=$(topo_name "$id") M_SERVER_ID=$id M_ROLE=$role M_LOCATION=$(python3 "$here/motd-info.py" location "$(topo_location "$id")") \
M_SERVER_ADMINS=$(python3 "$here/motd-info.py" admins "$id") M_NETWORK_OPERS=$(python3 "$here/motd-info.py" network) \
M_CHANNELS=$(python3 "$here/motd-info.py" channels) M_CONTACT=$(python3 "$here/motd-info.py" contact "$id") \
M_NETWORK=$NETWORK_NAME M_DOMAIN=$NETWORK_DOMAIN M_IRC=$IRC_HOSTNAME \
M_TLS_PORT=6697 M_PLAIN_PORT=6667 \
M_WEBCHAT=${WEBCHAT_HOST:-} M_WEBSITE=$WEBSITE_URL M_GUIDELINES=$GUIDELINES_URL \
M_HELP_CHANNEL=$HELP_CHANNEL M_ABUSE_CHANNEL=$ABUSE_CHANNEL M_SPAM_CHANNEL=$SPAM_CHANNEL \
M_SCHOOL_CHANNEL=$SCHOOL_CHANNEL M_ADMIN_EMAIL=$ADMIN_EMAIL \
awk '
	/^##/ { next }
	{
		line = $0; drop = 0; out = ""
		while (match(line, /\{[A-Z_]+\}/)) {
			key = substr(line, RSTART + 1, RLENGTH - 2)
			if (("M_" key) in ENVIRON) {
				v = ENVIRON["M_" key]; if (v == "") drop = 1
				out = out substr(line, 1, RSTART - 1) v
			} else {
				out = out substr(line, 1, RSTART + RLENGTH - 1)   # unknown: kept as it is
			}
			line = substr(line, RSTART + RLENGTH)
		}
		if (!drop) print out line
	}' "$t"
