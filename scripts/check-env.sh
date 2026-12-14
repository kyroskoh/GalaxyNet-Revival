#!/bin/sh
# check-env.sh - .env and .env.example must list the same settings, in the
# same order, so a new setting is never missing from either. Per-server settings
# are left out: they differ between this network and the example.
#   scripts/check-env.sh        exit 0 = in step
set -eu
cd "$(dirname "$0")/.."
# per-server settings (SERVER_<ID>_*, DB_NODE_<NODE>_ADDRESS, and the example network's HUB_* / LEAF<n>_*
# ports) describe each network's own servers, so they may differ
keys() { sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p' "$1" | grep -Ev '^(SERVER_[A-Z0-9_]+|DB_NODE_[A-Z0-9_]+_ADDRESS|HUB_(SERVER|SERVICES)_PORT|LEAF[0-9]+_(PORT|TLS_PORT|SERVER_PORT|NAME|ADDRESS))$'; }
if [ "$(keys .env)" = "$(keys .env.example)" ]; then
	echo ".env and .env.example list the same $(keys .env | wc -l) settings"
	exit 0
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
keys .env > "$T/a"; keys .env.example > "$T/b"
echo "check-env.sh: .env and .env.example differ (add a new setting to both, in the same place):" >&2
diff "$T/a" "$T/b" | sed -n 's/^< /  only in .env:          /p; s/^> /  only in .env.example:  /p' >&2
[ "$(sort "$T/a")" = "$(sort "$T/b")" ] && echo "  (the same settings, in a different order)" >&2
exit 1
