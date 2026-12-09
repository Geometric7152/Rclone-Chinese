#!/usr/bin/env bash
# 启动独立中文配置界面；使用 Rclone 官方二进制和本地配置 API。

set -uo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=日志函数.sh
source "$script_dir/日志函数.sh"

if [[ ${1:-} == "-h" || ${1:-} == "--help" ]]; then
  cat <<'EOF'
用法：bash 配置Rclone.sh

启动简体中文配置界面，支持 MEGA、Google Drive、Microsoft OneDrive、
Dropbox、Amazon S3 和 WebDAV，也可查看、重命名或删除已有远程。

配置通过仅监听本机并使用临时认证的 Rclone 控制接口提交；密码在中文界面
中隐藏输入，不会放入命令行参数。Rclone 本体不作修改，OAuth 授权页面
可能由 Rclone 官方流程打开。
EOF
  exit 0
fi

if (($# > 0)); then
  log_message 错误 "不支持位置参数；使用 --help 查看用法。" >&2
  exit 2
fi
if [[ ! -t 0 || ! -t 1 ]]; then
  log_message 错误 "配置向导需要交互式终端；请通过 SSH 直接运行。" >&2
  exit 2
fi
command -v rclone >/dev/null 2>&1 || {
  log_message 错误 "未找到 Rclone；请先运行一键安装配置脚本。" >&2
  exit 1
}
command -v python3 >/dev/null 2>&1 || {
  log_message 错误 "缺少 Python 3；中文配置界面需要 Python 3 标准库。" >&2
  exit 1
}
[[ -r "$script_dir/中文配置界面.py" ]] || {
  log_message 错误 "未找到中文配置界面程序：$script_dir/中文配置界面.py" >&2
  exit 1
}

exec python3 "$script_dir/中文配置界面.py"
