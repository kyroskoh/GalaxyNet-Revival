#!/bin/sh
# services-status.sh - which services process is running, and the failover lease.
#   ./scripts/services-status.sh
# Runs on the Docker host, in the project folder.
set -u
cd "$(dirname "$0")/.."
set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; [ -f secrets/galaxynet.env ] && . secrets/galaxynet.env; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; set +a
DB=${SERVICES_DB:-flatfile}
echo "database: $DB"
for c in services services2; do
	st=$(docker compose ps --all --format '{{.Status}}' "$c" 2>/dev/null | head -1)
	if [ -z "$st" ]; then echo "$c: not created"; continue; fi
	case "$st" in
		Up*) anope=$(docker compose exec -T "$c" sh -c 'pgrep -x services >/dev/null && echo "Anope running" || echo "standing by"' 2>/dev/null) ;;
		*) anope="stopped" ;;
	esac
	echo "$c: $st, ${anope:-not reachable}"
done
[ "$DB" = flatfile ] && { echo "(no failover: SERVICES_DB=flatfile)"; exit 0; }

# the lease, read through whichever services container is up (it has the clients)
c=$(docker compose ps --status running --format '{{.Service}}' services services2 2>/dev/null | head -1)
[ -n "$c" ] || { echo "neither services container is running"; exit 1; }
case "$DB" in
	mysql) q='mariadb -h "$DB_HOST" -P "${DB_PORT:-3306}" -u "$DB_USER" -N -B "$DB_NAME" -e "$Q"' ;;
	pgsql) q='psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" -t -A -c "$Q"' ;;
esac
NOW=$([ "$DB" = mysql ] && echo "UNIX_TIMESTAMP()" || echo "CAST(EXTRACT(EPOCH FROM now()) AS bigint)")
# | between the fields: holder and wanted_by may be empty
Q="SELECT CONCAT_WS('|', holder, expires - $NOW, wanted_by, initialized) FROM galaxynet_lease WHERE id = 1"
docker compose exec -T -e DB_HOST="$DB_HOST" -e Q="$Q" -e MYSQL_PWD="$DB_PASSWORD" -e PGPASSWORD="$DB_PASSWORD" "$c" sh -c "$q" 2>/dev/null \
	| while IFS='|' read -r holder left wanted init; do
		echo "lease: held by ${holder:-nobody}, ${left}s left; $([ -n "$wanted" ] && echo "$wanted wants it back; ")data imported: $([ "$init" = 1 ] && echo yes || echo no)"
	done
