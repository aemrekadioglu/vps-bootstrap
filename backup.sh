#!/usr/bin/env bash
# Daily backup for a Docker Compose app: database dump (optional) + named volumes + app folder.
#
#   ./backup.sh --app-dir /opt/myapp [--pg-service db --pg-user app --pg-db app] [--keep 7]
#
# Schedule: echo "0 3 * * * root /opt/vps-bootstrap/backup.sh --app-dir /opt/myapp" > /etc/cron.d/app-backup
set -euo pipefail

APP_DIR="" PG_SERVICE="" PG_USER="postgres" PG_DB="postgres" KEEP=7
BACKUP_DIR="${BACKUP_DIR:-/var/backups/apps}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-dir)    APP_DIR="$2"; shift 2 ;;
    --pg-service) PG_SERVICE="$2"; shift 2 ;;
    --pg-user)    PG_USER="$2"; shift 2 ;;
    --pg-db)      PG_DB="$2"; shift 2 ;;
    --keep)       KEEP="$2"; shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done
[[ -d "$APP_DIR" ]] || { echo "--app-dir must be an existing folder" >&2; exit 1; }

NAME="$(basename "$APP_DIR")"
STAMP="$(date +%Y%m%d-%H%M%S)"
DEST="$BACKUP_DIR/$NAME"
mkdir -p "$DEST"
cd "$APP_DIR"

if [[ -n "$PG_SERVICE" ]]; then
  docker compose exec -T "$PG_SERVICE" pg_dump -U "$PG_USER" -d "$PG_DB" --clean --if-exists \
    | gzip > "$DEST/db-$STAMP.sql.gz"
  echo "database -> $DEST/db-$STAMP.sql.gz"
fi

PROJECT="$(docker compose config 2>/dev/null | awk '/^name:/ {print $2; exit}')"
for vol in $(docker compose config --volumes 2>/dev/null); do
  full="$(docker volume ls -q --filter "label=com.docker.compose.project=$PROJECT" \
                              --filter "label=com.docker.compose.volume=$vol" | head -1)"
  [[ -n "$full" ]] || continue
  docker run --rm -v "$full":/data:ro -v "$DEST":/backup alpine tar czf "/backup/vol-$vol-$STAMP.tar.gz" -C /data .
  echo "volume $vol -> $DEST/vol-$vol-$STAMP.tar.gz"
done

tar --force-local -czf "$DEST/files-$STAMP.tar.gz" --exclude='./node_modules' --exclude='./.git' -C "$APP_DIR" .
echo "app files -> $DEST/files-$STAMP.tar.gz"

find "$DEST" -type f -mtime +"$KEEP" -delete
echo "done (keeping $KEEP days)"
