#!/bin/sh
# backup.sh - saves the services data (nicks, channels, memos) and secrets/.
#   ./scripts/backup.sh [folder]      (default: backups/)
# SERVICES_DB=flatfile: copies data/anope.db from the services container.
# mysql / pgsql: dumps the shared database (from the bundled db container, or
# through a services container when DB_HOST is your own server).
# Restore: see docs/MAINTENANCE.md, "Backups".
set -eu
cd "$(dirname "$0")/.."
set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; [ -f secrets/galaxynet.env ] && . secrets/galaxynet.env; [ -f ./.env.local ] && . ./.env.local; . ./scripts/network-defaults.sh; set +a
OUT=${1:-backups}
mkdir -p "$OUT"; chmod 700 "$OUT"
T=$(date +%Y%m%d-%H%M%S)
DB=${SERVICES_DB:-flatfile}
part=""
trap '[ -n "$part" ] && rm -f "$part"' EXIT
case "$DB" in
	flatfile)
		f="$OUT/anope-$T.db"; part="$f.part"
		docker compose exec -T services cat /opt/anope/data/anope.db > "$part" ;;
	mysql|pgsql)
		c=$(docker compose ps --status running --format '{{.Service}}' db 2>/dev/null | head -1)
		[ -n "$c" ] || c=$(docker compose ps --status running --format '{{.Service}}' services services2 | head -1)
		f="$OUT/anope-$T.sql.gz"; part="$f.part"
		if [ "$DB" = mysql ]; then
			docker compose exec -T -e DB_HOST="$DB_HOST" -e MYSQL_PWD="$DB_PASSWORD" "$c" sh -c 'mariadb-dump --single-transaction -h "$0" -P "$1" -u "$2" "$3"' \
				"$([ "$c" = db ] && echo 127.0.0.1 || echo "$DB_HOST")" "${DB_PORT:-3306}" "$DB_USER" "$DB_NAME" | gzip > "$part"
		else
			docker compose exec -T -e DB_HOST="$DB_HOST" -e PGPASSWORD="$DB_PASSWORD" "$c" sh -c 'pg_dump --clean --if-exists -h "$0" -p "$1" -U "$2" "$3"' \
				"$([ "$c" = db ] && echo 127.0.0.1 || echo "$DB_HOST")" "${DB_PORT:-5432}" "$DB_USER" "$DB_NAME" | gzip > "$part"
		fi ;;
	*) echo "SERVICES_DB: flatfile, mysql or pgsql" >&2; exit 1 ;;
esac
# a gzip of nothing is about 20 bytes: a real dump is far bigger
[ "$(wc -c < "$part")" -gt 100 ] || { echo "backup failed: nothing was saved" >&2; exit 1; }
mv "$part" "$f"; part=""
tar czf "$OUT/secrets-$T.tar.gz" --exclude=secrets/acme/client --exclude=secrets/acme/lock secrets .env
chmod 600 "$f" "$OUT/secrets-$T.tar.gz"
echo "saved $f and $OUT/secrets-$T.tar.gz ($(du -h "$f" | cut -f1))"
