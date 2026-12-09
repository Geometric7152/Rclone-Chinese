#!/usr/bin/env bash
# 使用 Rclone 列出远程内容，检查指定远程是否可访问。

set -uo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=日志函数.sh
source "$script_dir/日志函数.sh"

remote_name=${1:-}
config_file=${RCLONE_CONFIG:-}

用法() {
  printf '用法：%s 远程名称 [Rclone配置文件路径]\n' "${0##*/}" >&2
}

[[ -n "$remote_name" ]] || { 用法; log_message 错误 "请指定 Rclone 远程名称。" >&2; exit 2; }
[[ "$remote_name" =~ ^[A-Za-z0-9_.-]+$ ]] || { log_message 错误 "远程名称格式无效。" >&2; exit 2; }
if [[ -n "${2:-}" ]]; then config_file=$2; fi
for command_name in date dirname mktemp rm rclone sed tail; do
  command -v "$command_name" >/dev/null 2>&1 ||
    { log_message 错误 "缺少必要命令：$command_name。" >&2; exit 1; }
done

rclone_args=(--config)
if [[ -n "$config_file" ]]; then
  [[ "$config_file" != *[$'\r\n\t']* ]] || { log_message 错误 "Rclone 配置路径不能包含换行符或制表符。" >&2; exit 1; }
  [[ -r "$config_file" ]] || { log_message 错误 "Rclone 配置文件不可读取：$config_file" >&2; exit 1; }
  rclone_args+=("$config_file")
else
  if ! config_file=$(rclone config file 2>/dev/null) || [[ ! -r "$config_file" ]]; then
    log_message 错误 "无法获取可读取的 Rclone 配置文件路径。" >&2
    exit 1
  fi
  rclone_args+=("$config_file")
fi

log_message 信息 "正在检测远程“$remote_name”……"
temp_log=$(mktemp "${TMPDIR:-/tmp}/rclone-check.XXXXXXXX") ||
  { log_message 错误 "无法创建安全的临时日志文件。" >&2; exit 1; }
trap 'rm -f -- "$temp_log"' EXIT
if rclone "${rclone_args[@]}" lsd "$remote_name:" 2>"$temp_log"; then
  log_message 成功 "远程“$remote_name”连接正常。"
else
  log_message 错误 "远程检测失败，请检查网络、配置和访问权限。" >&2
  if [[ -s "$temp_log" ]]; then
    redact_rclone_log "$temp_log" >&2
  fi
  exit 1
fi
