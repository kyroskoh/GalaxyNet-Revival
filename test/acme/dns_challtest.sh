#!/usr/bin/env sh
# acme.sh DNS hook for the test CA (Pebble): puts the TXT record in
# pebble-challtestsrv's DNS through its management API.
#   CHALLTEST_URL   default http://127.0.0.1:8055
#   CHALLTEST_FAIL  yes = do not set the record (to test a failed validation)

dns_challtest_add() {
  [ "${CHALLTEST_FAIL:-no}" = yes ] && return 0
  curl -sf -X POST -d "{\"host\":\"$1.\",\"value\":\"$2\"}" "${CHALLTEST_URL:-http://127.0.0.1:8055}/set-txt" >/dev/null
}

dns_challtest_rm() {
  curl -sf -X POST -d "{\"host\":\"$1.\"}" "${CHALLTEST_URL:-http://127.0.0.1:8055}/clear-txt" >/dev/null || true
}
