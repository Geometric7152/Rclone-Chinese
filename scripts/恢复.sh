#!/usr/bin/env bash
# 将指定远程版本恢复到一个全新的本地目录，避免覆盖现有文件。

set -uo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=日志函数.sh
source "$script_dir/日志函数.sh"

remote_name=${1:-}
version_name=${2:-}
target_dir=${3:-}
config_file=${RCLONE_CONFIG:-}
[[ -n "${4:-}" ]] && config_file=$4

用法() {
  printf '用法：%s 远程名称 版本名称 本地新目录 [Rclone配置文件路径]\n' "${0##*/}" >&2
}

[[ -n "$remote_name" && -n "$version_name" && -n "$target_dir" ]] || {
  用法 >&2
  log_message 错误 "缺少必需参数。" >&2
  exit 2
}
while [[ "$target_dir" != "/" && "$target_dir" == */ ]]; do
  target_dir=${target_dir%/}
done
[[ "$target_dir" != *[$'\r\n\t']* ]] ||
  { log_message 错误 "恢复目标路径不能包含换行符或制表符。" >&2; exit 2; }
[[ "$remote_name" =~ ^[A-Za-z0-9_.-]+$ ]] || { log_message 错误 "远程名称格式无效。" >&2; exit 2; }
[[ "$version_name" =~ ^[A-Za-z0-9_-]+[0-9]{8}-[0-9]{6}(-[0-9]{2})?$ ]] ||
  { log_message 错误 "版本名称格式无效。" >&2; exit 2; }
[[ -n "$target_dir" && "${target_dir##*/}" != "." && "${target_dir##*/}" != ".." ]] ||
  { log_message 错误 "恢复目标必须是一个新的目录路径。" >&2; exit 2; }
for command_name in date dirname mktemp mv rm rclone sed tail; do
  command -v "$command_name" >/dev/null 2>&1 ||
    { log_message 错误 "缺少必要命令：$command_name。" >&2; exit 1; }
done

if [[ -z "$config_file" ]]; then
  config_file=$(rclone config file 2>/dev/null) || { log_message 错误 "无法获取 Rclone 配置路径。" >&2; exit 1; }
fi
[[ -r "$config_file" ]] || { log_message 错误 "Rclone 配置文件不可读取：$config_file" >&2; exit 1; }
[[ "$config_file" != *[$'\r\n\t']* ]] ||
  { log_message 错误 "Rclone 配置路径不能包含换行符或制表符。" >&2; exit 1; }
[[ ! -e "$target_dir" ]] || { log_message 错误 "目标路径已存在，拒绝覆盖：$target_dir" >&2; exit 1; }

target_parent=${target_dir%/*}
if [[ "$target_parent" == "$target_dir" ]]; then
  target_parent=.
elif [[ -z "$target_parent" ]]; then
  target_parent=/
fi
[[ -d "$target_parent" && -w "$target_parent" ]] ||
  { log_message 错误 "目标父目录不存在或不可写：$target_parent" >&2; exit 1; }
target_parent=$(cd -- "$target_parent" && pwd -P) || { log_message 错误 "无法解析目标父目录。" >&2; exit 1; }
target_dir="$target_parent/${target_dir##*/}"
staging_dir=$(mktemp -d "$target_parent/.rclone-restore.XXXXXXXX") ||
  { log_message 错误 "无法创建安全的恢复暂存目录。" >&2; exit 1; }
清理暂存目录() {
  if [[ -d "$staging_dir" ]]; then rm -rf -- "$staging_dir"; fi
}
trap 清理暂存目录 EXIT

显示Rclone错误() {
  log_message 错误 "$1" >&2
  if [[ -s "$temp_log" ]]; then redact_rclone_log "$temp_log" >&2; fi
}

remote_root=${RCLONE_BACKUP_REMOTE_DIR:-backups}
[[ -n "$remote_root" && "$remote_root" != /* && "$remote_root" != */ && "$remote_root" != *//* ]] ||
  { log_message 错误 "RCLONE_BACKUP_REMOTE_DIR 格式无效。" >&2; exit 2; }
[[ "$remote_root" != *[$'\r\n\t']* ]] ||
  { log_message 错误 "RCLONE_BACKUP_REMOTE_DIR 不能包含换行符或制表符。" >&2; exit 2; }
IFS='/' read -r -a remote_root_parts <<<"$remote_root"
for path_segment in "${remote_root_parts[@]}"; do
  [[ "$path_segment" != "." && "$path_segment" != ".." ]] ||
    { log_message 错误 "RCLONE_BACKUP_REMOTE_DIR 不能包含 . 或 .. 路径段。" >&2; exit 2; }
done
remote_source="$remote_name:$remote_root/$version_name"
temp_log=$staging_dir/rclone.log

log_message 信息 "正在从 $remote_source 恢复到新目录……"
if ! rclone --config "$config_file" --log-level ERROR --log-file "$temp_log" copy "$remote_source" "$staging_dir/内容" --create-empty-src-dirs; then
  显示Rclone错误 "恢复下载失败，请检查网络、远程权限和本地磁盘空间。"
  exit 1
fi
if ! rclone --config "$config_file" --log-level ERROR --log-file "$temp_log" check "$remote_source" "$staging_dir/内容" --one-way; then
  显示Rclone错误 "恢复内容验证失败；未生成目标目录。"
  exit 1
fi
if ! mv -nT -- "$staging_dir/内容" "$target_dir"; then
  log_message 错误 "恢复内容已下载并验证，但无法移动到目标目录：$target_dir" >&2
  exit 1
fi
if [[ -e "$staging_dir/内容" ]]; then
  log_message 错误 "恢复目标在任务执行期间已被创建；未覆盖该目标：$target_dir" >&2
  exit 1
fi
log_message 成功 "恢复完成，文件位于：$target_dir"
