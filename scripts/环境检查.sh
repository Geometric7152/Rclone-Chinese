#!/usr/bin/env bash
# 检查运行备份脚本所需的基础环境。

set -uo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=日志函数.sh
source "$script_dir/日志函数.sh"

check_failed=0
log_message 信息 "正在检查运行环境……"

if ((BASH_VERSINFO[0] < 4)); then
  log_message 错误 "需要 Bash 4 或更高版本；当前版本：$BASH_VERSION。"
  check_failed=1
else
  log_message 成功 "Bash 版本符合要求：$BASH_VERSION。"
fi

for command_name in date dirname find du grep mkdir mktemp mv readlink rm sed sort tail; do
  if command -v "$command_name" >/dev/null 2>&1; then
    log_message 成功 "已找到系统命令：$command_name。"
  else
    log_message 错误 "缺少系统命令：$command_name。"
    check_failed=1
  fi
done

if [[ $(TZ=UTC-8 date +%z 2>/dev/null) == "+0800" ]]; then
  log_message 成功 "已确认可按北京时间（UTC+8）生成时间戳。"
else
  log_message 错误 "当前 date 命令不支持北京时间所需的时区格式。"
  check_failed=1
fi

if command -v rclone >/dev/null 2>&1; then
  log_message 成功 "已安装 Rclone：$(rclone version 2>/dev/null | sed -n '1p')。"
  if config_path=$(rclone config file 2>/dev/null) && [[ -r "$config_path" ]]; then
    log_message 成功 "Rclone 配置文件可读取：$config_path。"
  else
    log_message 警告 "未找到可读取的 Rclone 配置文件；首次使用前请运行 rclone config。"
  fi
else
  log_message 错误 "未找到 Rclone，请先安装 Rclone 并确保其位于 PATH 中。"
  check_failed=1
fi

if ((check_failed)); then
  log_message 错误 "环境检查未通过。"
  exit 1
fi
log_message 成功 "环境检查完成。"
