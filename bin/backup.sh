#!/usr/bin/env bash
# Snapshot every Hermes instance dir onto the NAS share, then (if configured)
# push the snapshot off the machine with restic. Ported from openclaw-host's
# backup-to-nas.sh; same layout, same restic repo conventions.
#
# The NAS share sits on the same disk as $HERMES_ROOT, so the local snapshot
# only covers logical damage (bad upgrade, rm -rf, a corrupted DB). Only the
# restic copy survives losing the disk.
set -euo pipefail

ROOT=${HERMES_ROOT:-$HOME/hermes}
DEST=${DEST:-$HOME/nas/hermes-backup}
KEEP=${KEEP:-5}
# KEY=value file: RESTIC_REPOSITORY, RESTIC_PASSWORD_FILE, AWS_* and optionally
# TELEGRAM_BOT_TOKEN + ALERT_CHAT_ID for failure alerts.
RESTIC_ENV=${RESTIC_ENV:-$HOME/.config/restic/hermes.env}
RESTIC=${RESTIC:-$(command -v restic || echo "$HOME/bin/restic")}

if [ -f "$RESTIC_ENV" ]; then set -a; . "$RESTIC_ENV"; set +a; fi

alert() {
  echo "hermes backup: $*" >&2
  [ -n "${TELEGRAM_BOT_TOKEN:-}" ] && [ -n "${ALERT_CHAT_ID:-}" ] || return 0
  # URL via -K on stdin: as an argument the bot token would show in `ps` to every local user.
  printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TELEGRAM_BOT_TOKEN" |
  curl -fsS -m 15 -o /dev/null -K - \
    --data-urlencode "chat_id=$ALERT_CHAT_ID" \
    --data-urlencode "text=⚠️ Hermes backup ($(hostname)): $*" || true
}
trap 'alert "failed at line $LINENO (exit $?)"' ERR

exec 9>"$DEST.lock"
flock -n 9 || { echo "hermes backup: another run holds $DEST.lock" >&2; exit 0; }

mkdir -p "$DEST"
# MANIFEST is written last; a dir without one is a half-finished run.
for d in "$DEST"/2*/; do
  [ -d "$d" ] && [ ! -f "$d/MANIFEST" ] && rm -rf "$d"
done
prev=$(ls -1d "$DEST"/2*/ 2>/dev/null | tail -1 || true)
prev=${prev%/}
snap="$DEST/$(date +%Y-%m-%dT%H-%M-%S)"
mkdir -p "$snap"

# --link-dest must name the matching subtree of the previous snapshot, or rsync
# finds nothing to link and copies every byte.
linkto() { [ -n "$prev" ] && [ -d "$prev/$1" ] && echo "--link-dest=$prev/$1"; true; }

for dir in "$ROOT"/*/; do
  [ -d "$dir" ] || continue
  name=$(basename "$dir")
  # Excluded: re-fetchable caches and the venv/browser stores Hermes installs.
  # shellcheck disable=SC2046
  rsync -a --delete $(linkto "$name") \
    --exclude=cache --exclude=audio_cache --exclude=node_modules --exclude=.venv \
    --exclude='*-wal' --exclude='*-shm' \
    "$dir" "$snap/$name/"

  # A live SQLite file copied byte by byte can be torn, and its WAL holds
  # commits the main file lacks. Re-take each through the online backup API.
  # Temp name + rename: the rsync copy may be a hard link into the previous
  # snapshot, and writing through it would corrupt that one too.
  ( cd "$dir" && find . \( -name '*.db' -o -name '*.sqlite' \) -type f \
      -not -path './cache/*' -not -path './.venv/*' ) |
  while IFS= read -r rel; do
    out="$snap/$name/${rel#./}"
    python3 - "$dir/${rel#./}" "$out.tmp" <<'PY'
import sqlite3, sys
src = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True, timeout=30)
dst = sqlite3.connect(sys.argv[2])
src.backup(dst)
dst.close(); src.close()
PY
    mv -f "$out.tmp" "$out"
  done
done

# Listed before the redirect below creates MANIFEST inside $snap.
instances=$(ls "$snap")
{
  echo "created: $(date -Is)"
  echo "instances: $(echo $instances)"
  for n in $instances; do
    echo "image[$n]: $(docker inspect -f '{{.Config.Image}}' "hermes-$n" 2>/dev/null || echo none)"
  done
} > "$snap/MANIFEST"

ls -1d "$DEST"/2*/ 2>/dev/null | head -n -"$KEEP" | xargs -r rm -rf

echo "snapshot: $snap"
du -sh "$snap" "$DEST"

# Back up the snapshot, not the live dirs, so the remote copy has the
# consistent DB files. Not via a symlink: restic stores the link itself.
if [ -n "${RESTIC_REPOSITORY:-}" ]; then
  "$RESTIC" backup --quiet --host "$(hostname)" --tag hermes "$snap"
  echo "offsite: $("$RESTIC" snapshots --latest 1 --path "$snap" --compact | tail -n +3 | head -1)"
else
  echo "offsite: not configured (no RESTIC_REPOSITORY) — this copy dies with the disk" >&2
fi
