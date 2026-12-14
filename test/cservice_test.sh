#!/bin/sh
# cservice_test.sh - Cservice by services (NS LOSTPASS, EMAIL, CHANGENICK,
# BOTFLAG, NOVA's wait after a rejection, Q TRANSFER, Q SPAM) on the running
# TEST network.
# Turns services' mail to files for the test (the test reads the codes from
# them) and lets a channel be handed on after 20 seconds instead of 60 days,
# then puts services back as they were.
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
set -a; . "$GALAXYNET_ENV"; . secrets/galaxynet.env; set +a
mkdir -p .test/out
cat > .test/mail-file.yml <<'YML'
services:
  services:
    environment: { MAIL_MODE: file, TRANSFER_MIN_AGE: 20s }
YML
docker compose $DCFILES -f .test/mail-file.yml up -d --no-deps --force-recreate services >/dev/null 2>&1
STAFF=cst$$; STAFFPW=TestStaff$$x
SPAM=csp$$; SPAMPW=TestSpam$$x
./scripts/oper.sh add "$STAFF" netadmin '*' "$STAFFPW" >/dev/null 2>&1
./scripts/oper.sh add "$SPAM" spamcom '*' "$SPAMPW" >/dev/null 2>&1
sleep 10
vol=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/opt/anope/data"}}{{.Name}}{{end}}{{end}}' "$(docker compose ps -q services)")
docker compose run --rm -T -e TEST_STAFF_NAME="$STAFF" -e TEST_STAFF_PASS="$STAFFPW" \
	-e TEST_SPAM_NAME="$SPAM" -e TEST_SPAM_PASS="$SPAMPW" -e TEST_TRANSFER_AGE=20 --entrypoint python3 \
	-v "$PWD/test:/test:ro" -v "$vol:/svc:ro" -e PYTHONUNBUFFERED=1 test \
	-c 'import os, sys; os.symlink("/svc/outbox", "/outbox") if not os.path.exists("/outbox") else None; sys.argv = ["cservice_test.py"] + sys.argv[1:]; sys.path.insert(0, "/test"); exec(open("/test/cservice_test.py").read())' \
	--leaf sg1:6667 --hub sg2:6667 --oper-pass "$OPER_PASSWORD" > .test/out/cservice.log 2>&1
rc=$?
grep -v ' Container ' .test/out/cservice.log
./scripts/oper.sh del "$STAFF" >/dev/null 2>&1
./scripts/oper.sh del "$SPAM" >/dev/null 2>&1
docker compose up -d --no-deps --force-recreate services >/dev/null 2>&1
rm -f .test/mail-file.yml
exit $rc
