#!/usr/bin/env python3
"""通过 Rclone 官方本地配置 API 提供中文远程配置界面。"""

from __future__ import annotations

import base64
import getpass
import json
import os
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from typing import Any


服务商 = {
    "1": ("MEGA", "mega"),
    "2": ("Google Drive", "drive"),
    "3": ("Microsoft OneDrive", "onedrive"),
    "4": ("Dropbox", "dropbox"),
    "5": ("Amazon S3", "s3"),
    "6": ("WebDAV", "webdav"),
}

字段翻译 = {
    "config_shared_client_id": (
        "使用自定义 Google OAuth 应用",
        "一般用户可使用默认设置；只有配置了自己的 OAuth 应用时才需要启用。",
    ),
    "config_fs_advanced": ("配置高级选项", "通常可使用默认值；不熟悉高级参数时选择默认的“否”。"),
    "client_id": ("OAuth 客户端 ID", "按 Rclone 官方说明填写；不确定时保留默认值。"),
    "client_secret": ("OAuth 客户端密钥", "这是敏感信息，将以隐藏输入方式读取。"),
    "config_is_local": (
        "这台服务器能否打开浏览器进行授权",
        "SSH 服务器通常无法打开本地浏览器，请根据 Rclone 提示选择远程授权方式。",
    ),
    "scope": ("授权访问范围", "选择云盘访问范围；不确定时使用推荐默认值。"),
    "root_folder_id": ("根目录 ID", "留空通常使用云盘根目录。"),
    "team_drive": ("共享云端硬盘 ID", "仅在使用 Google Drive 共享云端硬盘时填写。"),
    "drive_id": ("Drive ID", "按 Rclone 提示填写；不确定时使用默认值。"),
    "drive_type": ("Drive 类型", "按 Rclone 提示选择个人云盘或组织云盘。"),
    "service_account_file": ("服务账号 JSON 文件路径", "仅在使用服务账号时填写。"),
    "token": ("OAuth 授权令牌", "敏感授权信息，将以隐藏输入方式读取。"),
    "config_token": (
        "OAuth 授权信息",
        "如果 Rclone 要求远程授权，请按提示完成授权后再填写返回的信息。",
    ),
    "user": ("用户名或账号", "填写服务商提供的登录账号。"),
    "username": ("用户名或账号", "填写服务商提供的登录账号。"),
    "pass": ("密码", "密码将以隐藏输入方式读取，不会显示在屏幕或命令行参数中。"),
    "password": ("密码", "密码将以隐藏输入方式读取，不会显示在屏幕或命令行参数中。"),
    "2fa": ("双重身份验证码", "仅在账号启用了双重身份验证时填写；否则留空。"),
    "url": ("WebDAV 服务地址", "填写服务商提供的 WebDAV 地址，包含正确的协议和路径。"),
    "vendor": ("WebDAV 服务类型", "选择对应服务商；不确定时参阅服务商和 Rclone 官方说明。"),
    "provider": ("S3 服务商", "选择实际使用的 S3 服务商或兼容服务。"),
    "env_auth": ("从环境变量读取凭据", "如未配置相应环境变量，通常选择否并按提示填写凭据。"),
    "access_key_id": ("访问密钥 ID", "这是敏感信息，请只填写服务商发放的访问密钥 ID。"),
    "secret_access_key": ("访问密钥", "这是敏感信息，将以隐藏输入方式读取。"),
    "session_token": ("临时会话令牌", "仅在使用临时凭据时填写；将以隐藏输入方式读取。"),
    "region": ("存储区域", "填写服务商要求的区域名称；不确定时核对服务商文档。"),
    "endpoint": ("服务端点", "S3 兼容服务按服务商文档填写；Amazon S3 通常可使用默认值。"),
    "location_constraint": ("区域约束", "填写与存储桶相同的区域；不确定时使用默认值。"),
    "acl": ("访问控制策略", "不确定时使用服务商推荐的默认值。"),
    "storage_class": ("存储类别", "选择服务商支持的类别；不确定时使用默认值。"),
    "server_side_encryption": ("服务端加密方式", "按服务商支持情况选择；不确定时使用默认值。"),
    "endpoint_url": ("服务端点", "按服务商官方文档填写完整地址。"),
    "account": ("账号名称", "填写服务商提供的账号名称。"),
    "key": ("密钥", "这是敏感信息，将以隐藏输入方式读取。"),
}

英文选项翻译 = {
    "true": "是",
    "false": "否",
    "yes": "是",
    "no": "否",
    "auto": "自动",
    "none": "无",
    "default": "默认",
    "personal": "个人",
    "business": "组织或企业",
}


def 日志(级别: str, 内容: str) -> None:
    时间 = datetime.now(timezone(timedelta(hours=8))).strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{时间}] [{级别}] {内容}", flush=True)


def 输入字段(选项: dict[str, Any], 类型: str) -> str:
    名称 = str(选项.get("Name", ""))
    中文名, 中文说明 = 字段翻译.get(名称, (名称, ""))
    print()
    日志("信息", f"配置项：{中文名}（{名称}）")
    if 中文说明:
        print(f"说明：{中文说明}")
    原始说明 = str(选项.get("Help", "")).strip()
    if 原始说明 and not 中文说明:
        print(f"Rclone 原始说明（尚无对应中文说明）：{原始说明}")
    elif 原始说明 and 名称 == "config_token":
        print(
            "远程授权方法：在可使用浏览器的设备上运行 "
            f'`rclone authorize "{类型}"`，然后将命令输出粘贴到此处。'
        )
        print("建议授权设备与服务器使用相同版本的 Rclone；详见 https://rclone.org/remote_setup/")

    默认值 = 选项.get("Default")
    有默认值 = "Default" in 选项 and 默认值 is not None
    是否必填 = bool(选项.get("Required", False))
    是否密码 = bool(选项.get("IsPassword", False))
    类型 = str(选项.get("Type", "string")).lower()
    示例 = 选项.get("Examples") or []
    独占选项 = bool(选项.get("Exclusive", False))

    if 有默认值:
        默认显示 = str(默认值)
        if 类型 == "bool":
            默认显示 = "是" if str(默认值).lower() == "true" else "否"
        print(f"默认值：{默认显示}")
    if 是否必填:
        print("此项必填。")

    if 独占选项 and 示例:
        print("可选值：")
        for 序号, 项 in enumerate(示例, 1):
            值 = str(项.get("Value", ""))
            帮助 = str(项.get("Help", "")).strip()
            标签 = 英文选项翻译.get(
                帮助.lower(), 英文选项翻译.get(值.lower(), 帮助 or 值)
            )
            print(f"  {序号}) {标签}（{值}）")
        while True:
            回答 = input("请输入编号或选项值：").strip()
            if not 回答 and 有默认值 and (not 是否必填 or str(默认值) != ""):
                默认选项 = str(默认值).lower()
                for 项 in 示例:
                    if str(项.get("Value", "")).lower() == 默认选项:
                        return str(项.get("Value", ""))
            if 回答.isdigit() and 1 <= int(回答) <= len(示例):
                return str(示例[int(回答) - 1].get("Value", ""))
            if any(str(项.get("Value", "")) == 回答 for 项 in 示例):
                return 回答
            日志("警告", "选项无效，请重新选择。")

    提示 = "请输入"
    if 有默认值:
        提示 += "；直接回车使用默认值"
    if 是否密码:
        提示 += "（输入内容不会显示）"
    提示 += "： "

    while True:
        if 是否密码:
            回答 = getpass.getpass(提示)
        else:
            回答 = input(提示)

        if not 回答 and 有默认值 and (not 是否必填 or str(默认值) != ""):
            return str(默认值).lower() if isinstance(默认值, bool) else str(默认值)
        if 类型 == "bool":
            规范化 = 回答.strip().lower()
            if 规范化 in {"y", "yes", "是", "true", "1"}:
                return "true"
            if 规范化 in {"n", "no", "否", "false", "0"}:
                return "false"
            if not 回答 and not 是否必填:
                return ""
            日志("警告", "请输入是或否。")
            continue
        if 是否必填 and not 回答:
            日志("警告", "此项不能为空。")
            continue
        return 回答


class RcloneAPI:
    def __init__(self, 地址: str, 用户名: str, 密码: str):
        self.地址 = 地址
        凭据 = base64.b64encode(f"{用户名}:{密码}".encode()).decode()
        self.请求头 = {
            "Authorization": f"Basic {凭据}",
            "Content-Type": "application/json",
        }
        self.打开器 = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def 请求(self, 方法: str, 数据: dict[str, Any]) -> dict[str, Any]:
        请求体 = json.dumps(数据, ensure_ascii=False).encode()
        请求 = urllib.request.Request(
            f"{self.地址}/{方法}", data=请求体, headers=self.请求头, method="POST"
        )
        try:
            with self.打开器.open(请求, timeout=30) as 响应:
                内容 = 响应.read()
        except urllib.error.HTTPError as 错误:
            raise RuntimeError(f"本地 Rclone 配置接口返回错误（HTTP {错误.code}）。") from None
        except (urllib.error.URLError, TimeoutError) as 错误:
            raise RuntimeError(f"无法连接本地 Rclone 配置接口：{错误.reason if hasattr(错误, 'reason') else 错误}") from None
        try:
            结果 = json.loads(内容)
        except json.JSONDecodeError:
            raise RuntimeError("Rclone 配置接口返回了无法识别的数据。") from None
        if not isinstance(结果, dict):
            raise RuntimeError("Rclone 配置接口返回的数据格式不正确。")
        return 结果


def 选择远程(api: RcloneAPI) -> tuple[str, str, str]:
    print("\n请选择要配置的云存储类型：")
    for 编号, (服务名, _) in 服务商.items():
        print(f"  {编号}) {服务名}")
    print(
        "\n准备信息：MEGA 需要账号和密码；Google Drive、Microsoft OneDrive、Dropbox "
        "通常需要浏览器授权；Amazon S3 需要服务商与访问凭据；WebDAV 需要服务地址和账号。"
    )
    while True:
        编号 = input("请输入选项编号（1-6）： ").strip()
        if 编号 in 服务商:
            服务名, 类型 = 服务商[编号]
            break
        日志("警告", "选项无效，请输入 1 到 6。")

    while True:
        远程名 = input("请输入远程名称（仅限字母、数字、点、下划线和连字符）： ").strip()
        if not 远程名 or not all(c.isascii() and (c.isalnum() or c in "_.-") for c in 远程名):
            日志("警告", "远程名称不能为空，且只能包含字母、数字、点、下划线和连字符。")
            continue
        break

    现有 = api.请求("config/listremotes", {})
    if 远程名 in 现有.get("remotes", []):
        raise RuntimeError(f"远程名称“{远程名}”已存在；为避免覆盖，向导已退出。")

    日志("信息", f"即将配置 {服务名}，远程名称为“{远程名}”。")
    日志("信息", "配置表单由中文界面显示；Rclone 本体保持原样，OAuth 授权页面可能由官方流程打开。")
    if input("确认开始配置？[Y/n] ").strip().lower() not in {"", "y", "yes", "是"}:
        raise KeyboardInterrupt
    return 远程名, 类型, 服务名


def 管理已有远程(api: RcloneAPI) -> bool:
    远程列表 = sorted(str(名称).strip(":") for 名称 in api.请求("config/listremotes", {}).get("remotes", []))
    if not 远程列表:
        日志("信息", "当前配置中没有可管理的远程。")
        return False

    print("\n已有远程：")
    for 序号, 名称 in enumerate(远程列表, 1):
        print(f"  {序号}) {名称}")

    while True:
        回答 = input("请选择远程编号，或直接回车返回： ").strip()
        if not 回答:
            return False
        if 回答.isdigit() and 1 <= int(回答) <= len(远程列表):
            名称 = 远程列表[int(回答) - 1]
            break
        日志("警告", "远程编号无效，请重新选择。")

    while True:
        print(
            f"\n管理远程“{名称}”：\n"
            "  1) 重命名\n"
            "  2) 删除\n"
            "  3) 返回远程列表"
        )
        操作 = input("请输入操作编号： ").strip()
        if 操作 == "1":
            新名称 = input("请输入新的远程名称（仅限字母、数字、点、下划线和连字符）： ").strip()
            if not 新名称 or not all(
                字符.isascii() and (字符.isalnum() or 字符 in "_.-") for 字符 in 新名称
            ):
                日志("警告", "远程名称不能为空，且只能包含字母、数字、点、下划线和连字符。")
                continue
            if 新名称 in 远程列表:
                日志("警告", f"远程名称“{新名称}”已存在。")
                continue
            api.请求("config/rename", {"new_name": 新名称, "old_name": 名称})
            日志("成功", f"远程“{名称}”已重命名为“{新名称}”。")
            return True
        if 操作 == "2":
            确信 = input(f"确认删除远程“{名称}”？删除后不可撤销。[y/N] ").strip().lower()
            if 确信 not in {"y", "yes", "是"}:
                日志("信息", "已取消删除。")
                continue
            api.请求("config/delete", {"name": 名称})
            日志("成功", f"远程“{名称}”已删除。")
            return True
        if 操作 == "3":
            return False
        日志("警告", "操作编号无效，请重新选择。")


def 配置远程(api: RcloneAPI, 名称: str, 类型: str) -> None:
    if 名称 in api.请求("config/listremotes", {}).get("remotes", []):
        raise RuntimeError(f"远程名称“{名称}”已存在；为避免覆盖，向导已退出。")

    参数: dict[str, str] = {}
    选项: dict[str, Any] = {"nonInteractive": True, "all": True}
    答复: dict[str, Any] = {}

    while True:
        请求参数: dict[str, Any] = {
            "name": 名称,
            "type": 类型,
            "parameters": 参数,
            "opt": 选项,
        }
        if 答复:
            请求参数["opt"] = {
                **选项,
                "continue": True,
                "state": 答复["state"],
                "result": 答复["result"],
            }
        结果 = api.请求("config/create", 请求参数)
        错误 = str(结果.get("Error", "")).strip()
        当前选项 = 结果.get("Option")
        状态 = str(结果.get("State", ""))

        if not 状态:
            return
        if not isinstance(当前选项, dict):
            raise RuntimeError("Rclone 没有返回可继续处理的配置问题。")
        if 错误:
            日志("警告", "Rclone 未接受当前输入；请核对该项后重新输入。")

        值 = 输入字段(当前选项, 类型)
        字段名 = str(当前选项.get("Name", ""))
        if 字段名:
            参数[字段名] = 值
        答复 = {"state": 状态, "result": 值}


def 启动配置服务() -> tuple[subprocess.Popen[bytes], RcloneAPI, Any]:
    可执行文件 = shutil.which("rclone")
    if not 可执行文件:
        raise RuntimeError("未找到 Rclone；请先运行一键安装脚本。")

    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as 套接字:
        套接字.bind(("127.0.0.1", 0))
        端口 = 套接字.getsockname()[1]

    用户名 = "rclone-cn-" + secrets.token_hex(8)
    密码 = secrets.token_urlsafe(32)
    环境 = os.environ.copy()
    环境["RCLONE_RC_USER"] = 用户名
    环境["RCLONE_RC_PASS"] = 密码

    临时日志 = tempfile.TemporaryFile(mode="w+b")
    进程 = subprocess.Popen(
        [可执行文件, "rcd", "--rc-addr", f"127.0.0.1:{端口}"],
        env=环境,
        stdin=subprocess.DEVNULL,
        stdout=临时日志,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    api = RcloneAPI(f"http://127.0.0.1:{端口}", 用户名, 密码)

    for _ in range(80):
        if 进程.poll() is not None:
            临时日志.seek(0)
            诊断 = 临时日志.read().decode(errors="replace")[-2000:]
            临时日志.close()
            raise RuntimeError(f"Rclone 本地配置服务启动失败。\n{诊断}")
        try:
            api.请求("config/listremotes", {})
            return 进程, api, 临时日志
        except (RuntimeError, urllib.error.URLError):
            time.sleep(0.1)

    进程.terminate()
    进程.wait(timeout=5)
    临时日志.seek(0)
    诊断 = 临时日志.read().decode(errors="replace")[-2000:]
    临时日志.close()
    raise RuntimeError(f"等待 Rclone 本地配置服务超时。\n{诊断}")


def 主程序() -> int:
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        日志("错误", "中文配置界面需要交互式终端，请通过 SSH 直接运行。")
        return 2
    进程: subprocess.Popen[bytes] | None = None
    临时日志: Any = None
    api: RcloneAPI | None = None
    远程名: str | None = None

    def 提示检查未完成配置() -> None:
        if api is None or 远程名 is None:
            return
        try:
            if 远程名 in api.请求("config/listremotes", {}).get("remotes", []):
                日志(
                    "警告",
                    f"远程“{远程名}”可能已留下未完成配置。请先检查配置；确认无需保留后，"
                    f'再运行 `rclone config delete "{远程名}"`，然后重新配置。',
                )
        except RuntimeError as 错误:
            日志("警告", f"无法确认是否留下未完成配置：{错误}")

    try:
        日志("信息", "正在安全启动仅监听本机的临时配置服务……")
        进程, api, 临时日志 = 启动配置服务()
        while True:
            print(
                "\n请选择操作：\n"
                "  1) 添加新远程\n"
                "  2) 管理已有远程\n"
                "  3) 退出"
            )
            操作 = input("请输入操作编号： ").strip()
            if 操作 == "1":
                远程名, 类型, 服务名 = 选择远程(api)
                配置远程(api, 远程名, 类型)
                远程列表 = api.请求("config/listremotes", {}).get("remotes", [])
                if 远程名 not in 远程列表:
                    raise RuntimeError("配置流程结束，但未能确认远程名称已保存。")
                日志("成功", f"{服务名} 远程“{远程名}”已配置并保存。")
                print(f'可使用以下命令测试连接：rclone lsd "{远程名}:"')
                return 0
            if 操作 == "2":
                管理已有远程(api)
                continue
            if 操作 == "3":
                日志("信息", "已退出配置向导。")
                return 0
            日志("警告", "操作编号无效，请重新选择。")
    except (EOFError, KeyboardInterrupt):
        日志("信息", "已取消配置；如配置尚未完成，不会报告成功。")
        提示检查未完成配置()
        return 130
    except (OSError, RuntimeError, ValueError) as 错误:
        日志("错误", str(错误))
        提示检查未完成配置()
        return 1
    finally:
        if 进程 is not None and 进程.poll() is None:
            进程.terminate()
            try:
                进程.wait(timeout=5)
            except subprocess.TimeoutExpired:
                进程.kill()
                进程.wait()
        if 临时日志 is not None:
            临时日志.close()


if __name__ == "__main__":
    raise SystemExit(主程序())
