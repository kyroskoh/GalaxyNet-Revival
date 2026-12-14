#!/bin/sh
# multihub_test.sh - two hubs, three leaves: linking, failover, optimisation,
# emergency leaf links and oper roles. Runs on the Docker host and REPLACES the
# running stack (its volumes are kept). Needs ./setup.sh to have been run.
#
#   hubs   hub (sg, core), ushub (us)       leaves  sg1 (sg), us1 (us), sg2 (no region)
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
mkdir -p .test; ENV=$(mktemp .test/multihub.XXXXXX.env)
cat "$GALAXYNET_ENV" > "$ENV"
cat >> "$ENV" <<'X'
HUBS=hub,ushub
LEAVES=sg1,sg2,us1
SERVER_HUB_REGION=sg
SERVER_USHUB_REGION=us
SERVER_SG1_REGION=sg
SERVER_SG2_REGION=
SERVER_US1_REGION=us
LINK_AUTOCONNECT=yes
LINK_OPTIMIZE=yes
LINK_CHECK_INTERVAL=5
LINK_REHOME_ROUNDS=2
X
export GALAXYNET_ENV="$ENV"
export COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:test/docker-compose.multihub.yml   # also for scripts/reload.sh
DC="docker compose"
set -a; . "$ENV"; . secrets/galaxynet.env; set +a
fails=0
ok()   { echo "  PASS  $1"; }
bad()  { echo "  FAIL  $1"; fails=$((fails + 1)); }
probe() { $DC run --rm -T --entrypoint python3 -v "$PWD/test:/t:ro" test /t/netprobe.py "$@"; }
step() { desc="$1"; shift; if out=$(probe "$@" 2>&1); then ok "$desc"; else bad "$desc"; echo "$out" | tail -3 | sed 's/^/        /'; fi; }

echo "== certificates and admin passwords for the new servers"
for id in ushub us1; do
	grep -q "^$(echo $id | tr a-z A-Z)_SPKIFP=" secrets/galaxynet.env || ./scripts/issue-cert.sh "$id" >/dev/null
done
grep -q '^SERVER_US1_ADMIN_PASSWORD=' secrets/galaxynet.env || \
	echo "SERVER_US1_ADMIN_PASSWORD=$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 16)" >> secrets/galaxynet.env
set -a; . secrets/galaxynet.env; set +a
# roles for the checks below
./scripts/oper.sh add tusadm hubadmin ushub TestHubAdm1n >/dev/null 2>&1
./scripts/oper.sh add thelper helper '*' TestHelp3r >/dev/null 2>&1

echo "== start: 2 hubs, 3 leaves"
$DC up -d --force-recreate hub ushub sg1 sg2 us1 services >/dev/null 2>&1
L1=sg1:6697; L3=us1:6697; A="admin $OPER_PASSWORD"
step "hubs form a star: ushub under the core hub; leaves pick their hub (region, then ping)" \
	uplinks $L1 $A "ushub=hub sg1=hub us1=ushub sg2=ushub" 120

echo "== the core hub goes down"
$DC stop hub >/dev/null 2>&1
step "sg1 moves to the remaining hub (ushub)" uplinks $L1 $A "sg1=ushub us1=ushub sg2=ushub hub=-" 120
step "services fail over to ushub" uplinks $L1 $A "services=ushub" 90

echo "== the core hub comes back"
$DC start hub >/dev/null 2>&1
step "ushub links back under the core; sg1 returns to its own region's hub" \
	uplinks $L1 $A "ushub=hub sg1=hub us1=ushub sg2=ushub" 150

echo "== all hubs down: emergency leaf-to-leaf links"
$DC stop hub ushub >/dev/null 2>&1
sleep 10
step "a server admin may NOT link leaves together" run $L3 serveradmin "$SERVER_US1_ADMIN_PASSWORD" "not a hub|Permission Denied" "CONNECT $(echo sg1).$NETWORK_DOMAIN"
step "a network admin links us1 to sg1 by hand" run $L3 $A "Link|connect" "CONNECT sg1.$NETWORK_DOMAIN"
step "... and sg2 to sg1" run sg2:6697 $A "Link|connect" "CONNECT sg1.$NETWORK_DOMAIN"
step "leaves are linked to each other" uplinks $L1 $A "us1=sg1 sg2=sg1" 60
$DC start hub ushub >/dev/null 2>&1
step "hubs back: linkd moves the leaves off the emergency links" \
	uplinks $L1 $A "ushub=hub sg1=hub us1=ushub sg2=ushub" 180

echo "== oper roles"
step "hub admin (ushub) may unlink a leaf under ushub" run $L1 tusadm TestHubAdm1n "Forced server disconnect of us1" "SQUIT us1.$NETWORK_DOMAIN :test"
step "hub admin (ushub) may NOT unlink a leaf under another hub" run $L1 tusadm TestHubAdm1n "Hub admins may only|Permission Denied" "SQUIT sg2.$NETWORK_DOMAIN :test" "SQUIT sg1.$NETWORK_DOMAIN :test"
step "helper may NOT route" run $L1 thelper TestHelp3r "Permission Denied" "SQUIT us1.$NETWORK_DOMAIN :x"
step "every oper can WALLOPS (a helper here)" run $L1 thelper TestHelp3r "WALLOPS :hello from a helper" "WALLOPS :hello from a helper"

echo "== turn a leaf into a hub (scripts/reload.sh, no restart)"
sed -i 's/^HUBS=hub,ushub$/HUBS=hub,ushub,us1/; s/^LEAVES=sg1,sg2,us1$/LEAVES=sg1,sg2/' "$ENV"
./scripts/reload.sh >/dev/null
step "us1 is now a hub: it links under the core hub" uplinks $L1 $A "us1=hub ushub=hub sg1=hub" 120
if $DC run --rm -T --entrypoint python3 test -c "import socket; socket.create_connection(('us1', 6667), timeout=3)" >/dev/null 2>&1; then
	bad "us1's client port is closed after becoming a hub"
else
	ok "us1's client port is closed after becoming a hub"
fi

./scripts/oper.sh del tusadm >/dev/null 2>&1; ./scripts/oper.sh del thelper >/dev/null 2>&1
rm -f "$ENV"
echo
[ $fails -eq 0 ] && echo "ALL PASSED" || echo "$fails CHECK(S) FAILED"
[ $fails -eq 0 ]
