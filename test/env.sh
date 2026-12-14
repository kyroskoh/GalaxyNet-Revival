# env.sh - sourced by the test scripts (from the project folder). The tests run
# on the example network in .env.example (hub, sg1, sg2), never on your own
# .env: give this machine the example's containers first:
#   GALAXYNET_ENV=.env.example ./scripts/compose-servers.sh
# GALAXYNET_ENV picks another settings file.
: "${GALAXYNET_ENV:=.env.example}"
case "$GALAXYNET_ENV" in /*|./*) ;; *) GALAXYNET_ENV="./$GALAXYNET_ENV" ;; esac
export GALAXYNET_ENV
[ -f docker-compose.override.yml ] || { echo "No server containers: run  GALAXYNET_ENV=.env.example ./scripts/compose-servers.sh  first"; exit 1; }
# with -f, Docker Compose reads only the files named: name the override too
DCFILES="-f docker-compose.yml -f docker-compose.override.yml"
