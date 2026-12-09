#!/usr/bin/env python3
"""按提示逐项驱动中文配置向导，确保 getpass 使用真实伪终端。"""

import errno
import os
import pty
import select
import signal
import sys
import time


模式 = sys.argv[2] if len(sys.argv) > 2 else "完整"
提示序列 = [
    ("请输入选项编号", "1" if 模式 == "MEGA" else "2"),
    ("请输入远程名称", "testmega" if 模式 == "MEGA" else "mydrive"),
    ("确认开始配置", "y"),
]

if 模式 == "完整":
    提示序列.extend(
        [
            ("直接回车使用默认值", ""),
            ("输入内容不会显示", "MOCKPASSWORD"),
        ]
    )
elif 模式 == "MEGA":
    提示序列.extend(
        [
            ("用户名或账号", "test@example.invalid"),
            ("输入内容不会显示", "not-a-real-password"),
            ("直接回车使用默认值", ""),
            ("请输入编号或选项值", ""),
        ]
    )
elif 模式 == "OAuth":
    提示序列[0] = ("请输入选项编号", "2")
    提示序列[1] = ("请输入远程名称", "testdrive")

子进程, 主端 = pty.fork()
if 子进程 == 0:
    os.execv("/bin/bash", ["bash", sys.argv[1]])

输出 = bytearray()
已发送 = 0
结束时间 = time.monotonic() + 20
退出状态 = None
动态阶段 = False
扫描位置 = 0
发现授权字段 = False

try:
    while time.monotonic() < 结束时间:
        就绪, _, _ = select.select([主端], [], [], 0.1)
        if 就绪:
            try:
                数据 = os.read(主端, 4096)
            except OSError as 错误:
                if 错误.errno == errno.EIO:
                    数据 = b""
                else:
                    raise
            if not 数据:
                break
            输出.extend(数据)

        if 已发送 < len(提示序列):
            提示, 输入值 = 提示序列[已发送]
            if 提示.encode() in 输出:
                os.write(主端, 输入值.encode() + b"\n")
                已发送 += 1
                if 模式 == "OAuth" and 已发送 == len(提示序列):
                    动态阶段 = True
                    扫描位置 = len(输出)
        elif 动态阶段:
            新输出 = 输出[扫描位置:]
            if b"config_token" in 新输出:
                发现授权字段 = True
                if "请输入".encode() in 新输出:
                    os.write(主端, b"\x03")
                    动态阶段 = False
                else:
                    扫描位置 = len(输出)
            elif 发现授权字段 and "请输入".encode() in 新输出:
                os.write(主端, b"\x03")
                动态阶段 = False
            elif "请输入编号或选项值".encode() in 新输出:
                回答 = "2" if "  1) Yes".encode() in 新输出 else "1"
                os.write(主端, 回答.encode() + b"\n")
                扫描位置 = len(输出)
            elif "请输入".encode() in 新输出:
                os.write(主端, b"\n")
                扫描位置 = len(输出)

        已结束, 状态 = os.waitpid(子进程, os.WNOHANG)
        if 已结束:
            退出状态 = os.waitstatus_to_exitcode(状态)
            break
    else:
        os.kill(子进程, signal.SIGKILL)
        os.waitpid(子进程, 0)
        print("[测试错误] 配置向导执行超时。", file=sys.stderr)
        sys.stdout.buffer.write(输出)
        raise SystemExit(124)

    while True:
        就绪, _, _ = select.select([主端], [], [], 0)
        if not 就绪:
            break
        try:
            数据 = os.read(主端, 4096)
        except OSError as 错误:
            if 错误.errno == errno.EIO:
                break
            raise
        if not 数据:
            break
        输出.extend(数据)
finally:
    os.close(主端)

sys.stdout.buffer.write(输出)
if 退出状态 is None:
    _, 状态 = os.waitpid(子进程, 0)
    退出状态 = os.waitstatus_to_exitcode(状态)
raise SystemExit(退出状态)
