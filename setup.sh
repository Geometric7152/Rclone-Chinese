#!/usr/bin/env bash
# 安装官方 Rclone 并启动项目中文配置向导；不修改 Rclone 本体。

set -Eeuo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
local_scripts_dir="$script_dir/scripts"
if [[ ! -d "$local_scripts_dir" ]]; then
  local_scripts_dir=$script_dir
fi
temp_dir=
install_stage=

北京时间() {
  local format=$1
  local offset
  offset=$(TZ=Asia/Shanghai date +%z 2>/dev/null || true)
  if [[ "$offset" == "+0800" ]]; then
    TZ=Asia/Shanghai date "$format"
  else
    TZ=UTC-8 date "$format"
  fi
}

日志() {
  printf '[%s] [%s] %s\n' "$(北京时间 '+%Y-%m-%d %H:%M:%S')" "$1" "$2"
}

清理() {
  if [[ -n "$install_stage" && -e "$install_stage" ]]; then
    rm -f -- "$install_stage"
  fi
  if [[ -n "$temp_dir" && -d "$temp_dir" ]]; then
    rm -rf -- "$temp_dir"
  fi
}
trap 清理 EXIT

失败() {
  日志 错误 "$1" >&2
  exit 1
}

[[ -t 0 && -t 1 ]] || {
  日志 错误 "此脚本需要在 SSH 交互终端运行，不能用于 1Panel 定时任务。" >&2
  exit 2
}

for command_name in date dirname id mkdir mktemp mv rm uname; do
  command -v "$command_name" >/dev/null 2>&1 || 失败 "缺少必要系统命令：$command_name。"
done
command -v python3 >/dev/null 2>&1 || 失败 "缺少 Python 3；中文配置界面需要 Python 3 标准库。"

if command -v rclone >/dev/null 2>&1; then
  if ! installed_version=$(rclone version 2>/dev/null); then
    失败 "检测到 Rclone 命令，但无法正常运行；请先检查现有安装。"
  fi
  日志 成功 "已检测到 Rclone：${installed_version%%$'\n'*}，将保留现有安装并继续配置。"
else
  [[ $(uname -s) == Linux ]] || 失败 "当前一键安装流程仅支持 Linux。"

  case "$(uname -m)" in
    x86_64|amd64) architecture=amd64 ;;
    aarch64|arm64) architecture=arm64 ;;
    armv7*) architecture=arm-v7 ;;
    armv6*) architecture=arm-v6 ;;
    i?86|x86) architecture=386 ;;
    arm*) architecture=arm ;;
    *) 失败 "暂不支持此 CPU 架构：$(uname -m)" ;;
  esac

  for command_name in awk curl gpg grep install sha256sum sed tr unzip; do
    command -v "$command_name" >/dev/null 2>&1 || 失败 "安装 Rclone 需要命令 $command_name；请先安装该系统工具。"
  done

  temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rclone-chinese-install.XXXXXXXX") ||
    失败 "无法创建安全的临时目录。"
  mkdir -m 700 "$temp_dir/gnupg" || 失败 "无法创建 GPG 临时目录。"
  export GNUPGHOME="$temp_dir/gnupg"

  日志 信息 "正在从 Rclone 官方站点获取最新稳定版本信息……"
  if ! curl -fsSL --retry 3 https://downloads.rclone.org/version.txt -o "$temp_dir/version.txt"; then
    失败 "获取 Rclone 版本失败，请检查网络连接。"
  fi
  version=$(sed -E 's/^rclone[[:space:]]+//' "$temp_dir/version.txt" | tr -d '\r\n')
  [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$ ]] ||
    失败 "Rclone 官方版本信息格式异常，已停止安装。"

  archive="rclone-${version}-linux-${architecture}.zip"
  download_root="https://downloads.rclone.org/$version"
  日志 信息 "正在下载 Rclone $version（Linux $architecture）及官方校验文件……"
  for download in "$archive" SHA256SUMS; do
    if ! curl -fsSL --retry 3 "$download_root/$download" -o "$temp_dir/$download"; then
      失败 "下载官方文件失败：$download。"
    fi
  done
  if ! curl -fsSL --retry 3 https://rclone.org/KEYS -o "$temp_dir/KEYS"; then
    失败 "获取 Rclone 官方签名公钥失败。"
  fi

  expected_fingerprint=FBF737ECE9F8AB18604BD2AC93935E02FF3B54FA
  日志 信息 "正在核验 Rclone 官方签名和安装包校验值……"
  if ! gpg --homedir "$GNUPGHOME" --batch --import "$temp_dir/KEYS" >/dev/null 2>&1; then
    失败 "导入 Rclone 官方签名公钥失败。"
  fi
  if ! gpg --homedir "$GNUPGHOME" --with-colons --list-keys 2>/dev/null |
    awk -F: '$1 == "fpr" { print $10 }' | grep -Fxq "$expected_fingerprint"; then
    失败 "Rclone 官方签名公钥指纹不匹配，已停止安装。"
  fi
  if ! signature_status=$(gpg --homedir "$GNUPGHOME" --batch --status-fd 1 \
    --verify "$temp_dir/SHA256SUMS" 2>"$temp_dir/gpg-error.log"); then
    失败 "Rclone 官方校验文件签名无效，已停止安装。"
  fi
  signing_fingerprint=$(awk '$2 == "VALIDSIG" { print $3 }' <<<"$signature_status")
  [[ "$signing_fingerprint" == "$expected_fingerprint" ]] ||
    失败 "校验文件并非由已确认的 Rclone 发布密钥签名。"
  if ! gpg --homedir "$GNUPGHOME" --batch --output "$temp_dir/SHA256SUMS.verified" \
    --decrypt "$temp_dir/SHA256SUMS" >/dev/null 2>&1; then
    失败 "无法读取已签名的 Rclone 校验清单。"
  fi

  if ! checksum_line=$(awk -v name="$archive" '$2 == name || $2 == "*" name { print; count++ } END { if (count != 1) exit 1 }' \
    "$temp_dir/SHA256SUMS.verified"); then
    失败 "官方校验清单中没有唯一匹配的安装包记录。"
  fi
  printf '%s\n' "$checksum_line" >"$temp_dir/archive.sha256"
  if ! (cd -- "$temp_dir" && sha256sum --check archive.sha256); then
    失败 "Rclone 安装包校验失败，已停止安装。"
  fi

  if [[ $(id -u) -eq 0 ]]; then
    install_dir=/usr/local/bin
  else
    [[ -n "${HOME:-}" ]] || 失败 "无法确定当前用户主目录。"
    install_dir="$HOME/.local/bin"
    mkdir -p -- "$install_dir" || 失败 "无法创建用户安装目录：$install_dir"
  fi
  [[ -d "$install_dir" && -w "$install_dir" ]] || 失败 "安装目录不可写：$install_dir"
  install_path="$install_dir/rclone"
  [[ ! -e "$install_path" ]] || 失败 "安装目标已存在但不在 PATH 中：$install_path；为避免覆盖，已停止。"

  日志 信息 "正在解压并安装到 $install_path ……"
  mkdir "$temp_dir/unpacked" || 失败 "无法创建解压目录。"
  if ! unzip -q "$temp_dir/$archive" -d "$temp_dir/unpacked"; then
    失败 "解压 Rclone 安装包失败。"
  fi
  binary_path="$temp_dir/unpacked/rclone-${version}-linux-${architecture}/rclone"
  [[ -f "$binary_path" && -x "$binary_path" ]] || 失败 "官方安装包中未找到预期的 Rclone 程序。"
  install_stage=$(mktemp "$install_dir/.rclone-install.XXXXXXXX") ||
    失败 "无法在安装目录创建临时文件。"
  if ! install -m 0755 "$binary_path" "$install_stage" ||
    ! mv -n -- "$install_stage" "$install_path"; then
    失败 "安装 Rclone 失败；请检查目录权限。"
  fi
  [[ ! -e "$install_stage" ]] || 失败 "安装目标在安装期间发生变化；未覆盖已有文件。"
  install_stage=
  export PATH="$install_dir:$PATH"
  if ! installed_version=$("$install_path" version 2>/dev/null); then
    失败 "Rclone 文件已安装，但启动验证失败。"
  fi
  日志 成功 "Rclone 安装完成：${installed_version%%$'\n'*}"
  if [[ $(id -u) -ne 0 ]]; then
    日志 警告 "当前用户安装在 $install_dir；新 SSH 会话如找不到 rclone，请将该目录加入 PATH。"
  fi
fi

if [[ -f "$local_scripts_dir/配置Rclone.sh" &&
  -f "$local_scripts_dir/日志函数.sh" &&
  -f "$local_scripts_dir/中文配置界面.py" ]]; then
  config_script="$local_scripts_dir/配置Rclone.sh"
else
  command -v curl >/dev/null 2>&1 || 失败 "下载中文配置向导需要 curl。"
  temp_dir=${temp_dir:-$(mktemp -d "${TMPDIR:-/tmp}/rclone-chinese-guide.XXXXXXXX")} ||
    失败 "无法创建中文配置向导的临时目录。"
  project_scripts="$temp_dir/project-scripts"
  mkdir -p -- "$project_scripts" || 失败 "无法创建向导文件目录。"
  raw_base=https://raw.githubusercontent.com/Geometric7152/Rclone-Chinese/main/scripts
  for helper in 配置Rclone.sh 日志函数.sh 中文配置界面.py; do
    if ! curl -fsSL --retry 3 "$raw_base/$helper" -o "$project_scripts/$helper"; then
      失败 "下载中文向导文件失败：$helper。"
    fi
  done
  config_script="$project_scripts/配置Rclone.sh"
fi

printf '\n'
日志 信息 "安装阶段完成，开始中文远程配置向导。"
if ! bash "$config_script"; then
  失败 "配置向导未能完成。Rclone 已安装；请先按向导提示检查可能的不完整远程，再重新运行本脚本。"
fi
日志 成功 "安装与配置流程已完成。"
