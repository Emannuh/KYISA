#!/usr/bin/env bash
# Runs ON THE SERVER (piped over SSH by GitHub Actions):
#   ssh deploy@host 'bash -s' -- <git-sha> < deploy/deploy.sh
# Expects /tmp/kyisa-<sha>.tar.gz to have been uploaded first.
#
# Builds the new image, starts it, waits for /healthz/, and rolls back
# to the previous release if the health check fails.
set -euo pipefail

SHA="${1:?usage: deploy.sh <git-sha>}"
KYISA_HOME="${KYISA_HOME:-/opt/kyisa}"
TARBALL="/tmp/kyisa-${SHA}.tar.gz"
RELEASE="${KYISA_HOME}/releases/${SHA}"
KEEP_RELEASES=3

export KYISA_HOME
[ -f "${KYISA_HOME}/.env" ] || { echo "Missing ${KYISA_HOME}/.env" >&2; exit 1; }
[ -f "$TARBALL" ] || { echo "Missing $TARBALL" >&2; exit 1; }

compose() {
  docker compose -p kyisa -f "$1/deploy/docker-compose.prod.yml" --env-file "${KYISA_HOME}/.env" "${@:2}"
}

wait_healthy() {
  for _ in $(seq 1 40); do
    status=$(docker inspect --format '{{.State.Health.Status}}' kyisa-web 2>/dev/null || echo missing)
    [ "$status" = "healthy" ] && return 0
    [ "$status" = "unhealthy" ] && return 1
    sleep 5
  done
  return 1
}

echo "==> Unpacking release ${SHA}"
rm -rf "$RELEASE"
mkdir -p "$RELEASE"
tar -xzf "$TARBALL" -C "$RELEASE"
rm -f "$TARBALL"
echo "$SHA" > "$RELEASE/.release"

PREVIOUS=""
[ -L "${KYISA_HOME}/current" ] && PREVIOUS="$(readlink -f "${KYISA_HOME}/current")"

# Caddyfile is mounted from a stable path so Caddy keeps its certificates
# and is only reloaded when the file actually changes.
CADDY_CHANGED=0
if ! cmp -s "$RELEASE/deploy/Caddyfile" "${KYISA_HOME}/Caddyfile"; then
  cp "$RELEASE/deploy/Caddyfile" "${KYISA_HOME}/Caddyfile"
  CADDY_CHANGED=1
fi

echo "==> Building image kyisa-web:${SHA}"
export KYISA_IMAGE_TAG="$SHA"
compose "$RELEASE" build web

echo "==> Starting containers"
compose "$RELEASE" up -d --remove-orphans

if [ "$CADDY_CHANGED" = 1 ]; then
  docker exec kyisa-caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile || true
fi

echo "==> Waiting for health check"
if wait_healthy; then
  ln -sfn "$RELEASE" "${KYISA_HOME}/current"
  echo "==> Release ${SHA} is live"
else
  echo "!!! Health check failed. Recent logs:" >&2
  docker logs --tail 80 kyisa-web >&2 || true
  if [ -n "$PREVIOUS" ] && [ -d "$PREVIOUS" ]; then
    PREV_SHA="$(cat "$PREVIOUS/.release")"
    echo "!!! Rolling back to ${PREV_SHA}" >&2
    export KYISA_IMAGE_TAG="$PREV_SHA"
    compose "$PREVIOUS" up -d --no-build web
  fi
  exit 1
fi

echo "==> Cleaning up old releases and images"
cd "${KYISA_HOME}/releases"
ls -1t | tail -n +$((KEEP_RELEASES + 1)) | while read -r old; do
  rm -rf "${KYISA_HOME}/releases/${old}"
  docker image rm "kyisa-web:${old}" >/dev/null 2>&1 || true
done
docker image prune -f >/dev/null
docker builder prune -f --filter 'until=168h' >/dev/null || true
echo "==> Deploy complete"
