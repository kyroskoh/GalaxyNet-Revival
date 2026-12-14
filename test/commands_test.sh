#!/bin/sh
# commands_test.sh - every services command on the running network, checked.
# Runs on the Docker host. Writes what services answered to
# web/src/data/replies.json (the website and its screenshots use it).
# Uses throwaway nicks and channels; it drops the channels it registers.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
set -a; . "$GALAXYNET_ENV"; . secrets/galaxynet.env; set +a
mkdir -p .test/out
# a network admin for the staff commands; services know it by its nick
STAFF=cstaff$$; STAFFPW=TestStaff$$x
./scripts/oper.sh add "$STAFF" netadmin '*' "$STAFFPW" >/dev/null 2>&1
docker compose run --rm -T -e TEST_STAFF_NAME="$STAFF" -e TEST_STAFF_PASS="$STAFFPW" --entrypoint python3 -v "$PWD/test:/test:ro" -v "$PWD/.test/out:/out" test \
	/test/commands_test.py --leaf sg1:6667 --hub sg2:6667 \
	--oper-nick "$OPER_NICK" --oper-pass "$OPER_PASSWORD" ${OPER_NICK_PASS:+--oper-nick-pass "$OPER_NICK_PASS"} \
	--record /out/replies.json "$@" > .test/out/run.log 2>&1
rc=$?
./scripts/oper.sh del "$STAFF" >/dev/null 2>&1
grep -v ' Container ' .test/out/run.log
[ -s .test/out/replies.json ] && cp .test/out/replies.json web/src/data/replies.json
exit $rc
