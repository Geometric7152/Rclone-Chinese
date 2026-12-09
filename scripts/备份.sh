#!/usr/bin/env bash
# 通用 Rclone 中文备份脚本，供命令行和 1Panel 计划任务调用。

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=日志函数.sh
source "$script_dir/日志函数.sh"

log_file=${RCLONE_BACKUP_LOG_FILE:-}
temp_dir=
RCLONE_LOG=
file_list=

显示帮助() {
  cat <<'EOF'
用法：备份.sh --source 本地目录 --remote 远程名称 [选项]

必需参数：
  --source PATH          要备份的本地目录
  --remote NAME          Rclone 配置中的远程名称（不带冒号）

可选参数：
  --remote-dir PATH      远程备份根目录（默认：backups）
  --retain COUNT         成功验证后保留的版本数（默认：5，最少：1）
  --name-prefix PREFIX   版本名称前缀（默认：backup-，仅限字母、数字、_、-）
  --config PATH          Rclone 配置文件路径
  --log-file PATH        中文日志文件路径（默认仅输出到标准输出）
  -h, --help             显示此帮助

也可使用环境变量：RCLONE_BACKUP_SOURCE、RCLONE_BACKUP_REMOTE、
RCLONE_BACKUP_REMOTE_DIR、RCLONE_BACKUP_RETAIN、RCLONE_BACKUP_NAME_PREFIX、
RCLONE_CONFIG、RCLONE_BACKUP_LOG_FILE。
EOF
}

日志() {
  local level=$1
  shift
  local timestamp
  timestamp=$(beijing_date '+%Y-%m-%d %H:%M:%S')
  printf '[%s] [%s] %s\n' "$timestamp" "$level" "$*"
  if [[ -n "$log_file" ]]; then
    if ! printf '[%s] [%s] %s\n' "$timestamp" "$level" "$*" >>"$log_file"; then
      printf '[错误] 无法写入日志文件：%s\n' "$log_file" >&2
      exit 1
    fi
  fi
}

清理临时文件() {
  if [[ -n "$temp_dir" && -d "$temp_dir" ]]; then
    if ! rm -rf -- "$temp_dir"; then
      日志 警告 "无法清理临时目录，请检查系统临时目录权限。"
    fi
  fi
}

backup_started=0
backup_finished=0
退出处理() {
  local exit_status=$?
  if ((backup_started == 1 && backup_finished == 0)); then
    end_time=$(beijing_date '+%Y-%m-%d %H:%M:%S')
    日志 信息 "备份任务异常结束，时间：$end_time；退出代码：$exit_status。"
  fi
  清理临时文件
  return "$exit_status"
}
trap 退出处理 EXIT

显示Rclone错误() {
  local general_message=$1
  日志 错误 "$general_message"
  if [[ -n "$RCLONE_LOG" && -s "$RCLONE_LOG" ]]; then
    日志 信息 "Rclone 错误详情（已过滤常见凭据字段）："
    redact_rclone_log "$RCLONE_LOG" | while IFS= read -r line; do
        日志 错误 "Rclone：$line"
      done
  fi
}

失败退出() {
  日志 错误 "$1"
  exit 1
}

source_dir=${RCLONE_BACKUP_SOURCE:-}
remote_name=${RCLONE_BACKUP_REMOTE:-}
remote_dir=${RCLONE_BACKUP_REMOTE_DIR:-backups}
retain_count=${RCLONE_BACKUP_RETAIN:-5}
name_prefix=${RCLONE_BACKUP_NAME_PREFIX:-backup-}
config_file=${RCLONE_CONFIG:-}

while (($#)); do
  case "$1" in
    --source)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--source 缺少参数。"; }
      source_dir=$2; shift 2 ;;
    --remote)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--remote 缺少参数。"; }
      remote_name=$2; shift 2 ;;
    --remote-dir)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--remote-dir 缺少参数。"; }
      remote_dir=$2; shift 2 ;;
    --retain)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--retain 缺少参数。"; }
      retain_count=$2; shift 2 ;;
    --name-prefix)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--name-prefix 缺少参数。"; }
      name_prefix=$2; shift 2 ;;
    --config)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--config 缺少参数。"; }
      config_file=$2; shift 2 ;;
    --log-file)
      (($# >= 2)) || { 显示帮助 >&2; 失败退出 "--log-file 缺少参数。"; }
      log_file=$2; shift 2 ;;
    -h|--help)
      显示帮助; exit 0 ;;
    *)
      显示帮助 >&2
      失败退出 "无法识别的参数：$1" ;;
  esac
done

[[ -n "$source_dir" ]] || 失败退出 "请通过 --source 指定本地备份目录。"
[[ "$source_dir" != *[$'\r\n\t']* ]] || 失败退出 "本地备份路径不能包含换行符或制表符。"
[[ -n "$remote_name" ]] || 失败退出 "请通过 --remote 指定 Rclone 远程名称。"
[[ "$remote_name" =~ ^[A-Za-z0-9_.-]+$ ]] || 失败退出 "远程名称格式无效，仅允许字母、数字、点、下划线和连字符。"
[[ "$retain_count" =~ ^[1-9][0-9]*$ && ${#retain_count} -le 18 ]] ||
  失败退出 "保留数量必须是 1 到 18 位的正整数。"
[[ "$name_prefix" =~ ^[A-Za-z0-9_-]+$ ]] || 失败退出 "版本名称前缀仅允许字母、数字、下划线和连字符。"
[[ ${#name_prefix} -le 64 ]] || 失败退出 "版本名称前缀不能超过 64 个字符。"
[[ -n "$remote_dir" && "$remote_dir" != /* && "$remote_dir" != */ && "$remote_dir" != *//* ]] ||
  失败退出 "远程目录必须是非空相对路径，且不能包含空路径段。"
[[ "$remote_dir" != *[$'\r\n\t']* ]] || 失败退出 "远程目录不能包含换行符或制表符。"
IFS='/' read -r -a path_parts <<<"$remote_dir"
for path_part in "${path_parts[@]}"; do
  [[ "$path_part" != "." && "$path_part" != ".." ]] || 失败退出 "远程目录不能包含 . 或 .. 路径段。"
done

for command_name in date dirname find du grep mkdir mktemp readlink rm sed sort tail rclone; do
  command -v "$command_name" >/dev/null 2>&1 || 失败退出 "缺少必要命令：$command_name。"
done
[[ -d "$source_dir" && -r "$source_dir" ]] || 失败退出 "本地备份目录不存在或不可读取：$source_dir"
source_dir=$(cd -- "$source_dir" && pwd -P) || 失败退出 "无法解析本地备份目录。"
if [[ -n "$log_file" ]]; then
  [[ "$log_file" != *[$'\r\n\t']* ]] || 失败退出 "日志路径不能包含换行符或制表符。"
  log_parent=${log_file%/*}
  if [[ "$log_parent" == "$log_file" ]]; then
    log_parent=.
  elif [[ -z "$log_parent" ]]; then
    log_parent=/
  fi
  log_name=${log_file##*/}
  [[ "$log_name" != "." && "$log_name" != ".." ]] || 失败退出 "日志路径必须指向一个文件。"
  mkdir -p -- "$log_parent" || 失败退出 "无法创建日志目录：$log_parent"
  log_parent=$(cd -- "$log_parent" && pwd -P) || 失败退出 "无法解析日志目录。"
  log_file="$log_parent/$log_name"
  [[ ! -L "$log_file" ]] || 失败退出 "日志文件不能是符号链接，请指定普通文件路径。"
  [[ "$log_file" != "$source_dir" && "$log_file" != "$source_dir"/* ]] ||
    失败退出 "日志文件不能位于备份源目录内，以免备份内容在运行中变化。"
  : >>"$log_file" || 失败退出 "无法创建或写入日志文件：$log_file"
fi

start_time=$(beijing_date '+%Y-%m-%d %H:%M:%S')
backup_started=1
日志 信息 "备份任务开始，时间：$start_time"
日志 信息 "正在检查运行环境……"

temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rclone-backup.XXXXXXXX") ||
  失败退出 "无法创建安全的临时目录。"
RCLONE_LOG=$temp_dir/rclone.log
file_list=$temp_dir/文件清单

if [[ -z "$config_file" ]]; then
  if ! config_file=$(rclone config file 2>"$RCLONE_LOG"); then
    显示Rclone错误 "无法读取 Rclone 配置文件位置。"
    exit 1
  fi
fi
[[ -f "$config_file" && -r "$config_file" ]] || 失败退出 "Rclone 配置文件不存在或不可读取：$config_file"
config_file=$(readlink -f -- "$config_file") || 失败退出 "无法解析 Rclone 配置文件的实际路径。"
[[ "$config_file" != *[$'\r\n\t']* ]] || 失败退出 "Rclone 配置路径不能包含换行符或制表符。"
config_parent=${config_file%/*}
if [[ "$config_parent" == "$config_file" ]]; then
  config_parent=.
elif [[ -z "$config_parent" ]]; then
  config_parent=/
fi
config_name=${config_file##*/}
config_parent=$(cd -- "$config_parent" && pwd -P) || 失败退出 "无法解析 Rclone 配置文件目录。"
config_file="$config_parent/$config_name"
[[ "$config_file" != "$source_dir" && "$config_file" != "$source_dir"/* ]] ||
  失败退出 "Rclone 配置文件位于备份源目录内；为避免上传云存储凭据，请将配置文件移出源目录。"
[[ -z "$log_file" || "$log_file" != "$config_file" ]] ||
  失败退出 "日志文件不能与 Rclone 配置文件相同。"
日志 成功 "运行环境检查通过。"
日志 信息 "正在检查 Rclone 安装和配置……"
if ! rclone_version=$(rclone version 2>"$RCLONE_LOG"); then
  显示Rclone错误 "无法读取 Rclone 版本。"
  exit 1
fi
日志 信息 "检测到 ${rclone_version%%$'\n'*}"
if ! remote_list=$(rclone --config "$config_file" listremotes 2>"$RCLONE_LOG"); then
  显示Rclone错误 "读取 Rclone 远程配置失败。"
  exit 1
fi
if ! grep -Fxq -- "$remote_name:" <<<"$remote_list"; then
  失败退出 "配置文件中未找到远程名称“$remote_name”，请检查 rclone config。"
fi
日志 成功 "Rclone 配置正常，远程“$remote_name”已配置。"

日志 信息 "正在统计本地备份内容……"
if ! find "$source_dir" -type f -print0 >"$file_list"; then
  失败退出 "读取本地目录失败，请检查权限或磁盘状态。"
fi
file_count=0
while IFS= read -r -d '' _; do
  ((file_count += 1))
done <"$file_list"
if ! disk_usage=$(du -sk -- "$source_dir" 2>"$temp_dir/du.log"); then
  日志 警告 "无法统计目录大小；备份仍将继续。"
  dir_size=未知
else
  size_kb=${disk_usage%%[[:space:]]*}
  if [[ "$size_kb" =~ ^[0-9]+$ ]]; then
    dir_size=$((size_kb * 1024))
  else
    dir_size=未知
  fi
fi
日志 信息 "待备份文件数：$file_count；目录大小：${dir_size} 字节。"

remote_root="$remote_name:$remote_dir"
日志 信息 "正在检查远程备份目录……"
if ! rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" mkdir "$remote_root"; then
  显示Rclone错误 "无法访问或创建远程备份目录，请检查网络、权限和远程配置。"
  exit 1
fi
if ! directory_listing=$(rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" lsf "$remote_root" --dirs-only --format p); then
  显示Rclone错误 "无法读取远程备份目录，已停止以避免误清理。"
  exit 1
fi

time_suffix=$(beijing_date '+%Y%m%d-%H%M%S')
version_name="$name_prefix$time_suffix"
attempt=0
while grep -Fxq -- "$version_name/" <<<"$directory_listing"; do
  ((attempt += 1))
  ((attempt <= 99)) || 失败退出 "同一秒内的版本名称已冲突过多次，请稍后重试。"
  printf -v suffix '%02d' "$attempt"
  version_name="$name_prefix$time_suffix-$suffix"
done
remote_version_dir="$remote_root/$version_name"

日志 信息 "正在上传到 $remote_name……"
if ! rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" copy \
  "$source_dir" "$remote_version_dir" --create-empty-src-dirs; then
  显示Rclone错误 "备份上传失败，请检查网络连接、远程权限和剩余空间。"
  exit 1
fi
日志 成功 "版本 $version_name 上传完成，正在验证远程备份……"
if ! rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" check \
  "$source_dir" "$remote_version_dir" --one-way; then
  显示Rclone错误 "远程备份验证失败；为保护历史数据，本次不会清理任何旧版本。"
  exit 1
fi
日志 成功 "远程备份验证通过。"

日志 信息 "正在检查历史备份版本……"
if ! directory_listing=$(rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" lsf "$remote_root" --dirs-only --format p); then
  显示Rclone错误 "无法读取历史备份列表；新备份已验证，未执行清理。"
  exit 1
fi
version_regex="^${name_prefix}[0-9]{8}-[0-9]{6}(-[0-9]{2})?"
if ! version_list=$(grep -E "${version_regex}/$" <<<"$directory_listing" | sed 's#/$##' | LC_ALL=C sort -r); then
  显示Rclone错误 "无法安全整理远程版本列表；新备份已验证，未执行清理。"
  exit 1
fi
mapfile -t version_array <<<"$version_list"
contains_new_version=0
for existing_version in "${version_array[@]}"; do
  [[ "$existing_version" == "$version_name" ]] && contains_new_version=1
done
if ((contains_new_version == 0)); then
  显示Rclone错误 "远程列表中未找到刚验证的版本；为安全起见未执行清理。"
  exit 1
fi

日志 信息 "正在清理过期版本（保留最近 $retain_count 个）……"
if ((${#version_array[@]} > retain_count)); then
  for ((index = retain_count; index < ${#version_array[@]}; index++)); do
    old_version=${version_array[$index]}
    [[ "$old_version" =~ ${version_regex}$ ]] || 失败退出 "待清理版本名称校验失败，已停止清理。"
    if ! rclone --config "$config_file" --log-level ERROR --log-file "$RCLONE_LOG" purge "$remote_root/$old_version"; then
      显示Rclone错误 "清理过期版本 $old_version 失败；请检查远程权限。"
      exit 1
    fi
    日志 信息 "已清理过期版本：$old_version"
  done
else
  日志 信息 "当前版本数未超过保留数量，无需清理。"
fi

end_time=$(beijing_date '+%Y-%m-%d %H:%M:%S')
日志 成功 "备份任务完成。版本：$version_name；文件数：$file_count；目录大小：${dir_size} 字节。"
日志 信息 "备份结束时间：$end_time"
backup_finished=1
