#!/usr/bin/env bash
# Nightly PostgreSQL dump, keeps the last 14 days on the instance.
# Off-instance copies come from the daily EBS snapshot policy (see deploy/README.md).
set -euo pipefail

DIR=/opt/kyisa/backups
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT="$DIR/kyisa-$STAMP.dump"

docker exec kyisa-db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$OUT.partial"
mv "$OUT.partial" "$OUT"
chmod 600 "$OUT"
find "$DIR" -name 'kyisa-*.dump' -mtime +14 -delete
echo "$(date -u) backup ok: $OUT ($(du -h "$OUT" | cut -f1))"
