#!/bin/sh
# Installs the GalaxyNet config + secrets and runs Anope in the foreground.
set -e
C=/opt/anope/conf
[ -f /galaxynet/secrets.conf ] || { echo "Missing secrets - run ./setup.sh first"; exit 1; }
cp /galaxynet/conf/*.conf "$C/"
cp /galaxynet/secrets.conf "$C/secrets.conf"
[ -f "$C/services.motd" ] || echo "Welcome to GalaxyNet Services." > "$C/services.motd"
# secrets on the host are private (mode 600), so copy as root, then hand over
chown -R anope:anope "$C" /opt/anope/data
chmod 600 "$C/secrets.conf"
exec setpriv --reuid=anope --regid=anope --init-groups /opt/anope/bin/services --nofork --confdir="$C"
