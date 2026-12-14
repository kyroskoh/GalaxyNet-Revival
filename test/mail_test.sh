#!/bin/sh
# mail_test.sh - e-mail sending and receiving through the bundled Mailpit inbox.
# Runs on the Docker host: starts Mailpit, restarts services sending to it,
# runs test/mail_test.py, then restarts services with your own mail settings.
# Mailpit keeps running so you can look at the mails: http://127.0.0.1:8025
set -u
cd "$(dirname "$0")/.."
. ./test/env.sh
set -a; . "$GALAXYNET_ENV"; . secrets/galaxynet.env; set +a
export COMPOSE_PROFILES=mail
TESTDC="docker compose $DCFILES -f test/docker-compose.mail.yml"

$TESTDC up -d mailpit || { echo "could not start Mailpit (docker compose --profile mail up -d mailpit)"; exit 1; }
$TESTDC up -d --no-deps services >/dev/null 2>&1     # the test waits until services answer
docker compose run --rm -T --entrypoint python3 -v "$PWD/test:/test:ro" test /test/mail_test.py --leaf sg1:6667 --hub sg2:6667 \
	--oper-nick "$OPER_NICK" --oper-pass "$OPER_PASSWORD"
rc=$?

docker compose up -d --no-deps services >/dev/null 2>&1     # back to secrets/galaxynet.env's MAIL_MODE
echo "Mailpit inbox: http://${MAILPIT_UI_PORT:-127.0.0.1:8025}   (stop: docker compose --profile mail stop mailpit)"
exit $rc
