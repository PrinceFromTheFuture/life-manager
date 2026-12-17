#!/usr/bin/env bash
# Deploys Spindle on the Hetzner box. Run on the server, from anywhere:
#   /opt/spindle/repo/infra/hetzner/deploy.sh
#
# Touches only Spindle: its own compose project, containers, network, volumes
# and images. It never prunes globally, because other stacks (Kantara) share
# this Docker daemon.
set -euo pipefail

ROOT=/opt/spindle
REPO=$ROOT/repo
COMPOSE="docker compose -p spindle -f $REPO/infra/hetzner/docker-compose.yml --env-file $ROOT/.env"

exec 9>"$ROOT/deploy.lock"
flock 9

test -f "$ROOT/.env" || { echo "missing $ROOT/.env (see infra/hetzner/env.example)"; exit 1; }
test -f "$ROOT/cloudflared/config.yml" || { echo "missing $ROOT/cloudflared/config.yml"; exit 1; }

if [ -d "$REPO/.git" ]; then
  git -C "$REPO" fetch --quiet origin main
  git -C "$REPO" reset --quiet --hard origin/main
else
  git clone --quiet https://github.com/PrinceFromTheFuture/life-manager.git "$REPO"
fi

# The desk volumes predate this stack; make sure they exist either way.
docker volume inspect accountant-desk-auth >/dev/null 2>&1 || docker volume create accountant-desk-auth >/dev/null
docker volume inspect accountant-desk-cache >/dev/null 2>&1 || docker volume create accountant-desk-cache >/dev/null

# Back up the API database before every deploy (keeps the last 14).
if docker ps --format '{{.Names}}' | grep -qx spindle-api; then
  mkdir -p "$ROOT/backups"
  docker exec spindle-api bun -e "const {Database}=require('bun:sqlite');new Database('/data/spindle.db').exec(\"VACUUM INTO '/data/backup.db'\")" \
    && docker cp spindle-api:/data/backup.db "$ROOT/backups/spindle-$(date +%Y%m%d-%H%M%S).db" \
    && docker exec spindle-api rm -f /data/backup.db
  ls -1t "$ROOT"/backups/spindle-*.db 2>/dev/null | tail -n +15 | xargs -r rm -f
fi

$COMPOSE build --pull
$COMPOSE up -d --remove-orphans

# Drop only Spindle's own superseded image layers.
docker image prune -f --filter "label=com.docker.compose.project=spindle" >/dev/null || true

for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:8090/health >/dev/null; then
    echo "spindle-api healthy"
    $COMPOSE ps
    exit 0
  fi
  sleep 2
done
echo "spindle-api did not become healthy"; $COMPOSE logs --tail 50 api; exit 1
