#!/usr/bin/env bash
set -euo pipefail
脚本目录=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
exec bash "$脚本目录/../scripts/备份.sh" \
  --source "${RCLONE_BACKUP_SOURCE:-/data}" --remote "s3backup" "$@"
