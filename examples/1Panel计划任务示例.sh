#!/usr/bin/env bash
set -euo pipefail
脚本目录=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
exec bash "$脚本目录/../scripts/备份.sh" \
  --source "${RCLONE_BACKUP_SOURCE:-/data}" \
  --remote "${RCLONE_BACKUP_REMOTE:-myremote}" \
  --remote-dir "${RCLONE_BACKUP_REMOTE_DIR:-backups}" \
  --retain "${RCLONE_BACKUP_RETAIN:-5}" "$@"
