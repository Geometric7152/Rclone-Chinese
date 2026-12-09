#!/usr/bin/env bash
# 提供统一的北京时间时间戳和简体中文日志格式。

beijing_date() {
  local format=$1
  local offset
  offset=$(TZ=Asia/Shanghai date +%z 2>/dev/null || true)
  if [[ "$offset" == "+0800" ]]; then
    TZ=Asia/Shanghai date "$format"
  else
    TZ=UTC-8 date "$format"
  fi
}

log_message() {
  local level=$1
  shift
  printf '[%s] [%s] %s\n' "$(beijing_date '+%Y-%m-%d %H:%M:%S')" "$level" "$*"
}

redact_rclone_log() {
  sed -E \
    -e 's#(://)[^/@ ]+@#\1[已隐藏]@#g' \
    -e 's/((password|token|secret|secret_key|secret_access_key|access_key|access_token|session_token|client_secret|authorization|api_key|refresh_token|client_id|signature)[=: ]+)[^ ,"]+/\1[已隐藏]/Ig' \
    -e 's/(Bearer[[:space:]]+)[A-Za-z0-9._~+\/=-]+/\1[已隐藏]/Ig' \
    "$1" | tail -n 20
}
