#!/usr/bin/env bash
# 使用模拟本地 Rclone 配置 API 和伪终端检查中文配置界面。

set -Eeuo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/rclone-config-wizard-test.XXXXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT

mkdir -p "$test_dir/bin"
: >"$test_dir/rclone.conf"

cat >"$test_dir/bin/rclone" <<'MOCK'
#!/usr/bin/env python3
import base64
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

if sys.argv[1:] == ["version"]:
    print("rclone vMOCK")
    raise SystemExit(0)

if len(sys.argv) < 3 or sys.argv[1] != "rcd":
    print("unexpected mock arguments", file=sys.stderr)
    raise SystemExit(2)

address = sys.argv[sys.argv.index("--rc-addr") + 1]
host, port = address.rsplit(":", 1)
with open(os.environ["MOCK_ADDRESS_FILE"], "w", encoding="utf-8") as file:
    file.write(address)

expected_auth = "Basic " + base64.b64encode(
    f'{os.environ["RCLONE_RC_USER"]}:{os.environ["RCLONE_RC_PASS"]}'.encode()
).decode()

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_POST(self):
        if self.headers.get("Authorization") != expected_auth:
            with open(os.environ["MOCK_AUTH_FAILURE_FILE"], "w", encoding="utf-8") as file:
                file.write("missing or invalid authorization")
            self.send_error(401)
            return
        length = int(self.headers.get("Content-Length", "0"))
        request = json.loads(self.rfile.read(length) or b"{}")
        if self.path == "/config/listremotes":
            remotes = []
            path = os.environ["MOCK_REMOTES_FILE"]
            if os.path.exists(path):
                with open(path, encoding="utf-8") as file:
                    remotes = [line.rstrip(":\n") for line in file if line.strip()]
            response = {"remotes": remotes}
        elif self.path == "/config/create":
            name = request["name"]
            remote_type = request["type"]
            if not request["opt"].get("nonInteractive") or not request["opt"].get("all"):
                self.send_error(400, "configuration must request all questions")
                return
            with open(os.environ["MOCK_CREATE_CALLS"], "a", encoding="utf-8") as file:
                file.write(f"{name} {remote_type}\n")
            options = request["opt"]
            if options.get("continue") and options.get("state") == "user-secret":
                with open(os.environ["MOCK_SECRET_FILE"], "w", encoding="utf-8") as file:
                    file.write(options["result"])
                with open(os.environ["MOCK_REMOTES_FILE"], "a", encoding="utf-8") as file:
                    file.write(name + ":\n")
                response = {"State": "", "Result": {}}
            elif options.get("continue") and options.get("state") == "client-id":
                response = {
                    "State": "user-secret",
                    "Option": {
                        "Name": "pass",
                        "Help": "The password for this service",
                        "Required": True,
                        "IsPassword": True,
                        "Type": "string",
                    },
                }
            else:
                response = {
                    "State": "client-id",
                    "Option": {
                        "Name": "client_id",
                        "Help": "Application client identifier",
                        "Default": "",
                        "Required": False,
                        "IsPassword": False,
                        "Type": "string",
                    },
                }
        else:
            self.send_error(404)
            return

        payload = json.dumps(response).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

ThreadingHTTPServer((host, int(port)), Handler).serve_forever()
MOCK
chmod +x "$test_dir/bin/rclone"

export PATH="$test_dir/bin:$PATH"
export RCLONE_CONFIG="$test_dir/rclone.conf"
export MOCK_ADDRESS_FILE="$test_dir/address"
export MOCK_AUTH_FAILURE_FILE="$test_dir/auth-failure"
export MOCK_CREATE_CALLS="$test_dir/create-calls"
export MOCK_REMOTES_FILE="$test_dir/remotes"
export MOCK_SECRET_FILE="$test_dir/secret"
export HTTP_PROXY=http://127.0.0.1:1
export http_proxy="$HTTP_PROXY"
export HTTPS_PROXY="$HTTP_PROXY"
export https_proxy="$HTTP_PROXY"
export ALL_PROXY="$HTTP_PROXY"
export all_proxy="$HTTP_PROXY"
unset NO_PROXY no_proxy

执行向导() {
  python3 "$repo_dir/tests/配置向导伪终端.py" \
    "$repo_dir/scripts/配置Rclone.sh" "${1:-完整}"
}

if ! output=$(python3 "$repo_dir/tests/配置向导伪终端.py" "$repo_dir/setup.sh" 完整 2>&1); then
  printf '[测试失败] 中文配置流程提前退出。\n%s\n' "$output" >&2
  exit 1
fi
if ! grep -q 'Google Drive 远程“mydrive”已配置并保存' <<<"$output"; then
  printf '[测试失败] 中文配置界面未能完成新远程配置。\n%s\n' "$output" >&2
  exit 1
fi
if ! grep -q '将保留现有安装并继续配置' <<<"$output"; then
  printf '[测试失败] 一键入口未保留现有 Rclone 安装。\n%s\n' "$output" >&2
  exit 1
fi
if ! grep -Fxq 'mydrive drive' "$MOCK_CREATE_CALLS"; then
  printf '[测试失败] 中文菜单未映射到正确的 Rclone 后端类型。\n' >&2
  exit 1
fi
if [[ $(cat "$MOCK_SECRET_FILE") != "MOCKPASSWORD" ]]; then
  printf '[测试失败] 中文界面未将隐藏输入传给 Rclone 本地配置 API。\n' >&2
  exit 1
fi
if ! grep -Eq '^127\.0\.0\.1:[0-9]+$' "$MOCK_ADDRESS_FILE"; then
  printf '[测试失败] 临时配置服务未限制为本机回环地址。\n' >&2
  exit 1
fi
if [[ -e "$MOCK_AUTH_FAILURE_FILE" ]]; then
  printf '[测试失败] 本地配置 API 请求未通过临时认证。\n' >&2
  exit 1
fi
if grep -q 'MOCKPASSWORD' <<<"$output"; then
  printf '[测试失败] 密码出现在终端输出中。\n' >&2
  exit 1
fi

if output=$(执行向导 重复 2>&1); then
  printf '[测试失败] 配置界面未拒绝覆盖同名远程。\n%s\n' "$output" >&2
  exit 1
fi
if ! grep -q '已存在；为避免覆盖' <<<"$output"; then
  printf '[测试失败] 同名远程冲突提示不正确。\n%s\n' "$output" >&2
  exit 1
fi

printf '[成功] 中文配置界面测试通过。\n'
