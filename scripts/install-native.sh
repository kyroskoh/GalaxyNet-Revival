#!/bin/sh
# install-native.sh - runs a GalaxyNet server or services WITHOUT Docker, on
# Ubuntu 24.04 or Debian 12 or newer, with systemd. Builds and installs the same
# software the Docker images contain, the same way:
#
#   sudo ./scripts/install-native.sh ircd       UnrealIRCd in /opt/unrealircd (a hub or a leaf)
#   sudo ./scripts/install-native.sh services   Anope in /opt/anope (services or services2)
#
# then start what this machine runs (see docs/DEPLOYMENT.md):
#   sudo systemctl enable --now galaxynet-ircd@sg1           (an id from HUBS or LEAVES)
#   sudo systemctl enable --now galaxynet-services@services  (or @services2)
#
# Run ./setup.sh first (or copy .env and secrets/ from the machine that did).
# UNREAL_URL and ANOPE_URL choose the source tarballs (a URL or file:///path).
# --rebuild builds again even if the software is already installed.
set -eu
ROLE=${1:-}
REBUILD=no; [ "${2:-}" = --rebuild ] && REBUILD=yes
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UNREAL_URL=${UNREAL_URL:-https://www.unrealircd.org/downloads/unrealircd-latest.tar.gz}
ANOPE_URL=${ANOPE_URL:-https://github.com/anope/anope/archive/refs/tags/2.0.21.tar.gz}
export DEBIAN_FRONTEND=noninteractive

[ "$(id -u)" = 0 ] || { echo "run as root (sudo)"; exit 1; }
case "$ROLE" in ircd|services) ;; *) sed -n '2,17p' "$0"; exit 1 ;; esac
[ -f "$ROOT/secrets/galaxynet.env" ] || { echo "no secrets/: run ./setup.sh first, or copy secrets/ here"; exit 1; }

fetch() {    # fetch URL DIR: unpacks a source tarball into DIR
	mkdir -p "$2"
	curl -fsSL "$1" | tar xz --strip-components=1 -C "$2"
}

# The paths the start scripts use, as in the containers:
#   /galaxynet/scripts, /galaxynet/secrets, /galaxynet/project -> this folder
mkdir -p /galaxynet
ln -sfn "$ROOT/scripts" /galaxynet/scripts
ln -sfn "$ROOT/secrets" /galaxynet/secrets
ln -sfn "$ROOT" /galaxynet/project

# loads .env and the secrets, then runs a command: as docker compose's env_file does
LOAD="set -a; . '$ROOT/.env'; . '$ROOT/secrets/galaxynet.env'; set +a;"

if [ "$ROLE" = ircd ]; then
	apt-get update -q
	apt-get install -y -q --no-install-recommends build-essential pkg-config curl ca-certificates openssl \
		libssl-dev libpcre2-dev libargon2-dev libsodium-dev libc-ares-dev libjansson-dev python3 util-linux
	id ircd >/dev/null 2>&1 || useradd -r -m -d /opt/unrealircd ircd
	if [ "$REBUILD" = yes ] || [ ! -x /opt/unrealircd/bin/unrealircd ]; then
		B=/tmp/galaxynet-unreal; rm -rf "$B"
		fetch "$UNREAL_URL" "$B"
		cp "$ROOT"/unrealircd/modules/*.c "$B/src/modules/third/"
		chown -R ircd:ircd "$B" /opt/unrealircd
		# UnrealIRCd will not build as root: build as ircd, with the Docker image's options
		P=/opt/unrealircd
		setpriv --reuid=ircd --regid=ircd --init-groups sh -c "cd '$B' && ./configure --enable-ssl --enable-dynamic-linking \
			--with-system-argon2 --with-bindir=$P/bin --with-datadir=$P/data --with-pidfile=$P/data/unrealircd.pid \
			--with-confdir=$P/conf --with-modulesdir=$P/modules --with-logdir=$P/logs --with-cachedir=$P/cache \
			--with-docdir=$P/doc --with-tmpdir=$P/tmp --with-privatelibdir=$P/lib --with-scriptdir=$P \
			--with-controlfile=$P/data/unrealircd.ctl --with-nick-history=2000 --with-permissions=0600 \
			&& make -j$(nproc) && make install"
		rm -rf "$B"
	fi
	cat > /etc/systemd/system/galaxynet-ircd@.service <<UNIT
# GalaxyNet IRC server %i (an id from HUBS or LEAVES in $ROOT/.env)
[Unit]
Description=GalaxyNet IRC server %i
After=network-online.target
Wants=network-online.target

[Service]
Environment=SERVER_ID=%i GALAXYNET_CONF=$ROOT/unrealircd/conf GALAXYNET_ENV_PATH=.env
ExecStart=/bin/sh -c "$LOAD exec '$ROOT/unrealircd/entrypoint.sh'"
# after changing .env, secrets/opers.conf or certificates: systemctl reload galaxynet-ircd@%i
ExecReload=/bin/sh -c "$LOAD exec /galaxynet/scripts/regen.sh"
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
	echo "installed UnrealIRCd. Start a server:  systemctl enable --now galaxynet-ircd@<id>   (ids: HUBS and LEAVES in .env)"
fi

if [ "$ROLE" = services ]; then
	apt-get update -q
	apt-get install -y -q --no-install-recommends build-essential cmake curl ca-certificates libssl-dev \
		libmariadb-dev libmariadb-dev-compat libpq-dev msmtp mariadb-client postgresql-client util-linux procps
	id anope >/dev/null 2>&1 || useradd -r -m -d /opt/anope anope
	if [ "$REBUILD" = yes ] || [ ! -x /opt/anope/bin/services ]; then
		B=/tmp/galaxynet-anope; rm -rf "$B"
		fetch "$ANOPE_URL" "$B"
		cp "$ROOT"/anope/modules/*.cpp "$B/modules/third/"
		ln -sf extra/m_ssl_openssl.cpp "$B/modules/m_ssl_openssl.cpp"
		ln -sf extra/m_mysql.cpp "$B/modules/m_mysql.cpp"
		# GalaxyNet logs in with AUTH: NS's reminder says so (as anope/Dockerfile)
		sed -i 's/IDENTIFY \\037password\\037/AUTH \\037nick\\037 \\037password\\037/' "$B/include/language.h"
		mkdir -p "$B/build"
		(cd "$B/build" && cmake -DINSTDIR=/opt/anope -DCMAKE_BUILD_TYPE=RELEASE .. && make -j"$(nproc)" && make install)
		chown -R anope:anope /opt/anope
		rm -rf "$B"
	fi
	install -m 755 "$ROOT/anope/sendmail.sh" /usr/local/bin/galaxynet-sendmail
	install -m 755 "$ROOT/anope/failover.sh" /usr/local/bin/galaxynet-failover
	cat > /etc/systemd/system/galaxynet-services@.service <<UNIT
# GalaxyNet services: %i is services, or services2 (SERVICES_DB=mysql or pgsql)
[Unit]
Description=GalaxyNet services (%i)
After=network-online.target
Wants=network-online.target

[Service]
Environment=SERVICES_INSTANCE=%i GALAXYNET_CONF=$ROOT/anope/conf GALAXYNET_ENV_PATH=.env
ExecStart=/bin/sh -c "$LOAD exec '$ROOT/anope/entrypoint.sh'"
# after changing SERVICES_HUBS or secrets/opers.conf: systemctl reload galaxynet-services@%i
ExecReload=/bin/sh -c "$LOAD /galaxynet/scripts/gen-anope.sh /opt/anope/conf && chown anope /opt/anope/conf/*.conf && kill -HUP \$\$(cat /opt/anope/data/services.pid)"
Restart=on-failure
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
	echo "installed Anope. Start services:  systemctl enable --now galaxynet-services@services   (or @services2)"
fi
command -v systemctl >/dev/null && systemctl daemon-reload 2>/dev/null || true
