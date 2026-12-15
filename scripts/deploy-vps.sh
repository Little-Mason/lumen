#!/usr/bin/env bash
# Auto-deploy helper, executed ON the VPS by the JihuLab `deploy-vps` job.
#
# Usage: bash deploy-vps.sh <sha> <archive.tgz>
#
# The archive is a source tarball produced by CI (no .git, node_modules,
# .next or .env). This script:
#   1. snapshots the current .next build (instant rename, same filesystem)
#   2. extracts the new source as the `lumen` user (keeps .env on the server)
#   3. reinstalls dependencies only when package-lock.json actually changed
#   4. rebuilds with the 1 GB heap the 2 GiB box needs
#   5. restarts systemd and polls /api/health
#   6. on ANY failure restores the previous build and restarts again
#
# It never touches the published Docker image, Caddy, or network config.
set -euo pipefail

SHA="${1:?usage: deploy-vps.sh <sha> <archive.tgz>}"
ARCHIVE="${2:?usage: deploy-vps.sh <sha> <archive.tgz>}"
APP=/opt/lumen
HEALTH_URL=http://127.0.0.1:3000/api/health
LOG=/var/log/lumen-deploy.log

log() { printf '[lumen-deploy %s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee >(sudo -n tee -a "$LOG" >/dev/null 2>&1) 2>/dev/null || true; }
die() { log "ERROR: $*"; exit 1; }

restore_previous() {
  log "rolling back to previous build"
  if [ -d "$APP/.next.rollback" ]; then
    sudo -u lumen rm -rf "$APP/.next"
    sudo -u lumen mv "$APP/.next.rollback" "$APP/.next"
  fi
  if [ -d "$APP/node_modules.rollback" ]; then
    sudo -u lumen rm -rf "$APP/node_modules"
    sudo -u lumen mv "$APP/node_modules.rollback" "$APP/node_modules"
  fi
  sudo -n systemctl restart lumen || true
}

[ -f "$ARCHIVE" ] || die "archive not found: $ARCHIVE"
[ -d "$APP" ] || die "app directory not found: $APP"
cd "$APP"

OLD_HASH=$(sha256sum "$APP/package-lock.json" 2>/dev/null | cut -d' ' -f1 || echo "")

# 1. snapshot current build (rename is instant and keeps the old build intact)
sudo -u lumen rm -rf "$APP/.next.rollback"
if [ -d "$APP/.next" ]; then
  sudo -u lumen mv "$APP/.next" "$APP/.next.rollback"
  log "snapshot previous build -> .next.rollback"
fi

# 2. extract new source; .env is never in the archive, so it stays as-is
sudo -u lumen tar xzf "$ARCHIVE" -C "$APP"
log "extracted source for $SHA"

# 3. dependencies: only reinstall when the lockfile changed, with its own rollback
NEW_HASH=$(sha256sum "$APP/package-lock.json" | cut -d' ' -f1)
if [ "$OLD_HASH" != "$NEW_HASH" ]; then
  log "package-lock changed -> npm ci"
  sudo -u lumen rm -rf "$APP/node_modules.rollback"
  if [ -d "$APP/node_modules" ]; then
    sudo -u lumen mv "$APP/node_modules" "$APP/node_modules.rollback"
  fi
  if ! sudo -u lumen env npm ci --no-audit --no-fund; then
    restore_previous
    die "npm ci failed; previous state restored"
  fi
else
  log "package-lock unchanged -> reusing node_modules"
fi

# 4. build (2 GiB box: 1 GB heap, never run two builds at once)
log "building production bundle"
if ! sudo -u lumen env NODE_OPTIONS=--max-old-space-size=1024 npm run build; then
  restore_previous
  die "build failed; previous state restored"
fi

# 5. restart and health gate
sudo -n systemctl restart lumen
ok=0
for i in $(seq 1 20); do
  if curl -fsS --max-time 4 "$HEALTH_URL" 2>/dev/null | grep -q '"status":"ok"'; then
    ok=1
    break
  fi
  sleep 3
done
if [ "$ok" -ne 1 ]; then
  restore_previous
  die "health check failed; previous state restored"
fi

printf '%s\n' "$SHA" | sudo -u lumen tee "$APP/.deployed-sha" >/dev/null
sudo -u lumen rm -rf "$APP/.next.rollback" "$APP/node_modules.rollback"
log "SUCCESS sha=$SHA build=$(cat "$APP/.next/BUILD_ID" 2>/dev/null || echo unknown)"
