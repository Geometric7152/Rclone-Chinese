#!/usr/bin/env bash
# 使用隔离的模拟 Rclone 后端验证备份清理保护逻辑。

set -Eeuo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/rclone-chinese-test.XXXXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT

mkdir -p "$test_dir/bin" "$test_dir/source" "$test_dir/remote"
printf '测试内容\n' >"$test_dir/source/file.txt"
: >"$test_dir/rclone.conf"

cat >"$test_dir/bin/rclone" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == config && ${2:-} == file ]]; then
  printf '%s\n' "$MOCK_CONFIG_PATH"
  exit 0
fi
if [[ ${1:-} == version ]]; then
  printf 'rclone vTEST\n'
  exit 0
fi

while (($#)); do
  case "$1" in
    --config|--log-level)
      (( $# >= 2 )) || exit 2
      shift 2 ;;
    --log-file)
      (( $# >= 2 )) || exit 2
      mock_log_file=$2
      shift 2 ;;
    *)
      command=$1
      shift
      break ;;
  esac
done

remote_path() {
  local value=$1
  [[ "$value" == mock:* ]] || { printf 'unexpected remote: %s\n' "$value" >&2; exit 2; }
  printf '%s/%s' "$MOCK_REMOTE_ROOT" "${value#mock:}"
}

case "$command" in
  listremotes)
    printf 'mock:\n' ;;
  mkdir)
    mkdir -p "$(remote_path "$1")" ;;
  lsf)
    path=$(remote_path "$1")
    if [[ -d "$path" ]]; then
      find "$path" -mindepth 1 -maxdepth 1 -type d -printf '%f/\n' | sort
    fi ;;
  copy)
    source=$1
    if [[ "$source" == mock:* ]]; then
      source_path=$(remote_path "$source")
      mkdir -p "$2"
      cp -R "$source_path/." "$2/"
    else
      destination=$(remote_path "$2")
      mkdir -p "$destination"
      cp -R "$source/." "$destination/"
    fi ;;
  check)
    if [[ ${MOCK_FAIL_CHECK:-0} == 1 ]]; then
      printf 'token=MOCKSECRET password=MOCKPASSWORD\nsimulated checksum mismatch\n' >>"${mock_log_file:?}"
      exit 1
    fi ;;
  lsd)
    [[ -d "$(remote_path "$1")" ]] ;;
  purge)
    destination=$(remote_path "$1")
    printf '%s\n' "$destination" >>"$MOCK_PURGE_LOG"
    rm -rf -- "$destination" ;;
  *)
    printf 'unexpected command: %s\n' "$command" >&2
    exit 2 ;;
esac
MOCK
chmod +x "$test_dir/bin/rclone"

export PATH="$test_dir/bin:$PATH"
export MOCK_CONFIG_PATH="$test_dir/rclone.conf"
export MOCK_REMOTE_ROOT="$test_dir/remote"
export MOCK_PURGE_LOG="$test_dir/purges"

运行备份() {
  bash "$repo_dir/scripts/备份.sh" \
    --source "$test_dir/source" --remote mock --remote-dir "backups" \
    --retain "$1" --log-file "$test_dir/backup.log"
}

断言() {
  if ! "$@"; then
    printf '[测试失败] %s\n' "$*" >&2
    exit 1
  fi
}

environment_output=$(bash "$repo_dir/scripts/环境检查.sh")
断言 grep -q '\[成功\].*环境检查完成' <<<"$environment_output"

# 新版本通过校验后，按保留数量清理最旧版本。
mkdir -p "$test_dir/remote/backups/backup-20200101-000000" \
  "$test_dir/remote/backups/backup-20200102-000000"
if ! 运行备份 2 >"$test_dir/success.out" 2>&1; then
  cat "$test_dir/success.out" >&2
  printf '[测试失败] 正常备份流程未成功。\n' >&2
  exit 1
fi
version_count=$(find "$test_dir/remote/backups" -mindepth 1 -maxdepth 1 -type d | wc -l)
断言 test "$version_count" -eq 2
断言 test -s "$MOCK_PURGE_LOG"
断言 grep -q '\[成功\] 远程备份验证通过' "$test_dir/success.out"
断言 grep -Eq '^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\] \[信息\]' "$test_dir/backup.log"

# 恢复只写入新目录，并在成功后提供原始文件内容。
latest_version=$(find "$test_dir/remote/backups" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -r | head -n 1)
bash "$repo_dir/scripts/恢复.sh" mock "$latest_version" "$test_dir/restored" "$test_dir/rclone.conf" \
  >"$test_dir/restore.out"
断言 cmp "$test_dir/source/file.txt" "$test_dir/restored/file.txt"
mkdir "$test_dir/existing"
printf '不得覆盖\n' >"$test_dir/existing/keep.txt"
if bash "$repo_dir/scripts/恢复.sh" mock "$latest_version" "$test_dir/existing" "$test_dir/rclone.conf" \
  >"$test_dir/existing.out" 2>&1; then
  printf '[测试失败] 恢复脚本覆盖了已存在目录。\n' >&2
  exit 1
fi
断言 test "$(cat "$test_dir/existing/keep.txt")" = "不得覆盖"
if MOCK_FAIL_CHECK=1 bash "$repo_dir/scripts/恢复.sh" mock "$latest_version" "$test_dir/failed-restore" "$test_dir/rclone.conf" \
  >"$test_dir/restore-failure.out" 2>&1; then
  printf '[测试失败] 恢复校验失败时脚本错误地返回成功。\n' >&2
  exit 1
fi
断言 test ! -e "$test_dir/failed-restore"

# 远程检测脚本应以成功/失败状态报告连通性。
bash "$repo_dir/scripts/云盘检测.sh" mock "$test_dir/rclone.conf" >"$test_dir/remote-check.out"
断言 grep -q '\[成功\] 远程“mock”连接正常' "$test_dir/remote-check.out"

# 校验失败时必须保留旧版本，且不触发 purge。
rm -rf -- "$test_dir/remote/backups"
mkdir -p "$test_dir/remote/backups/backup-20200101-000000"
: >"$MOCK_PURGE_LOG"
if MOCK_FAIL_CHECK=1 运行备份 1 >"$test_dir/failure.out" 2>&1; then
  printf '[测试失败] 模拟校验失败时脚本错误地返回成功。\n' >&2
  exit 1
fi
断言 test -d "$test_dir/remote/backups/backup-20200101-000000"
断言 test ! -s "$MOCK_PURGE_LOG"
断言 grep -q '不会清理任何旧版本' "$test_dir/failure.out"
断言 grep -q '备份任务异常结束.*退出代码：1' "$test_dir/failure.out"
断言 grep -q 'token=\[已隐藏\].*password=\[已隐藏\]' "$test_dir/failure.out"
if grep -q 'MOCKSECRET\|MOCKPASSWORD' "$test_dir/failure.out"; then
  printf '[测试失败] 日志泄露了模拟凭据。\n' >&2
  exit 1
fi

# 危险远程路径必须在调用远程操作前拒绝。
if bash "$repo_dir/scripts/备份.sh" \
  --source "$test_dir/source" --remote mock --remote-dir "../outside" \
  >"$test_dir/path.out" 2>&1; then
  printf '[测试失败] 危险远程路径未被拒绝。\n' >&2
  exit 1
fi
断言 grep -q '远程目录不能包含 . 或 .. 路径段' "$test_dir/path.out"
断言 test ! -s "$MOCK_PURGE_LOG"

# 日志和含凭据的配置文件均不得落入备份源目录。
if bash "$repo_dir/scripts/备份.sh" \
  --source "$test_dir/source" --remote mock --log-file "$test_dir/source/backup.log" \
  >"$test_dir/log-path.out" 2>&1; then
  printf '[测试失败] 备份日志被允许写入备份源目录。\n' >&2
  exit 1
fi
断言 grep -q '日志文件不能位于备份源目录内' "$test_dir/log-path.out"
printf 'config = test\n' >"$test_dir/source/private-rclone.conf"
if bash "$repo_dir/scripts/备份.sh" \
  --source "$test_dir/source" --remote mock --config "$test_dir/source/private-rclone.conf" \
  >"$test_dir/config-path.out" 2>&1; then
  printf '[测试失败] 配置文件被允许放在备份源目录内。\n' >&2
  exit 1
fi
断言 grep -q 'Rclone 配置文件位于备份源目录内' "$test_dir/config-path.out"

printf '[成功] 备份安全测试全部通过。\n'
