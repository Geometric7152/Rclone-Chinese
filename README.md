# Rclone-Chinese

让 Rclone 更容易理解，让云端备份更简单。

Rclone-Chinese 是面向简体中文用户的 Rclone 外围脚本与文档项目。项目不修改 Rclone 核心程序，不内置云盘账号或密钥；通过中文提示、版本化备份、恢复工具和故障说明，帮助用户安全地管理云端文件。

## 项目目标与特点

- 使用简体中文说明操作步骤、状态和错误原因；品牌名称、Rclone 原生命令及技术参数保持原样。
- 通用备份脚本通过 Rclone 远程名称工作，不绑定云盘或特定应用。
- 每次备份写入独立的日期时间版本目录，上传后执行远端校验，通过后才允许清理旧版本。
- 恢复到一个尚不存在的本地目录，并在下载校验通过后才生成目标目录，避免覆盖已有文件。
- 支持自定义本地路径、远程名称和目录、版本保留数、版本名前缀、日志路径及 Rclone 配置文件路径。
- 可由 1Panel 非交互式计划任务直接执行；脚本以退出码报告成功或失败。

## 当前功能

| 功能 | 状态 |
| --- | --- |
| 环境与 Rclone 安装检查 | 已实现：`scripts/环境检查.sh` |
| 中文远程配置界面 | 已实现：`scripts/配置Rclone.sh`；配置字段通过 Rclone 本地 API 逐项显示，未收录字段会保留原始名称或说明；OAuth 授权可能仍显示英文 |
| 通用中文备份、远端校验和版本保留 | 已实现：`scripts/备份.sh` |
| 新目录恢复与恢复校验 | 已实现：`scripts/恢复.sh` |
| 远程连通性检测 | 已实现：`scripts/云盘检测.sh` |
| 云盘服务商授权 | 配置表单使用中文界面；OAuth 和服务商授权按 Rclone 官方流程完成 |
| 加密、数据库一致性快照、并发锁与断点编排 | 尚未实现；需要时请先自行设计和验证方案 |

## 系统要求

- Linux 常见发行版；备份脚本需要 Bash 4 或更高版本及 `rclone`。
- 一键安装和中文配置向导需要 Python 3、`curl`；首次安装 Rclone 还需要 `gpg`、`unzip`、`sha256sum` 等常见工具。
- 脚本还使用 `date`、`dirname`、`find`、`du`、`grep`、`mkdir`、`mktemp`、`mv`、`readlink`、`rm`、`sed`、`sort` 和 `tail` 等常见 Linux 命令。
- 使用 `rclone check` 校验；对应远程后端必须支持 Rclone 所需的校验能力。若后端不支持哈希，Rclone 可能使用其他校验方式或报告不支持，需以实际测试为准。
- BusyBox 环境未作为完整支持目标；其 Bash 版本和工具选项可能不兼容。建议在目标机器运行 `bash scripts/环境检查.sh` 并完成小规模备份验证。

## 安装

### SSH 一键安装与中文配置

在 Linux SSH 终端运行以下命令。脚本会在未安装时下载并验证 Rclone 官方安装包；如果已安装则保留现有版本，然后启动中文配置界面：

```bash
curl -fsSL "https://raw.githubusercontent.com/Geometric7152/Rclone-Chinese/main/setup.sh" -o /tmp/rclone-chinese-setup.sh \
  && bash /tmp/rclone-chinese-setup.sh
```

安装器仅支持 Linux，并要求 Python 3。配置密码在中文界面中隐藏输入；Rclone 本体不修改。部分不常见配置项会显示原始技术字段或 Rclone 官方说明，OAuth 授权页面也可能仍为英文。首次使用前请审阅脚本；网络中断时可从本项目仓库获取 [setup.sh](setup.sh) 检查内容。

若希望先查看再执行，可先单独下载并阅读脚本：

```bash
curl -fsSL "https://raw.githubusercontent.com/Geometric7152/Rclone-Chinese/main/setup.sh" -o /tmp/rclone-chinese-setup.sh
less /tmp/rclone-chinese-setup.sh
bash /tmp/rclone-chinese-setup.sh
```

指定 Rclone 配置文件路径时，可在执行安装器前设置 `RCLONE_CONFIG`：

```bash
RCLONE_CONFIG="/安全路径/rclone.conf" bash /tmp/rclone-chinese-setup.sh
```

### 获取备份工具

一键安装入口只负责安装 Rclone 并创建远程配置。要使用本项目的备份、恢复等脚本，请获取完整仓库：

```bash
git clone https://github.com/Geometric7152/Rclone-Chinese.git
cd Rclone-Chinese
bash scripts/环境检查.sh
```

也可按 Rclone 官方安装文档单独安装 Rclone，再获取本项目文件并赋予脚本执行权限：

   ```bash
   chmod +x scripts/*.sh examples/*.sh
   ```

运行环境检查：

   ```bash
   bash scripts/环境检查.sh
   ```

## 配置与首次使用

在已获取完整仓库的情况下，也可直接启动中文配置界面：

```bash
bash scripts/配置Rclone.sh
```

向导使用中文菜单选择服务商和远程名称，通过仅监听本机并使用临时认证的 Rclone 配置 API 逐项完成配置。常见字段有中文名称和说明；未收录字段会显示原始字段名称或 Rclone 原始说明，OAuth 授权页面可能仍为英文。中途取消时，Rclone 可能已保存不完整远程；向导会提示检查，并说明如何在确认后手动删除。默认配置文件由 Rclone 选择；如需指定其他文件，可设置 `RCLONE_CONFIG` 环境变量后运行向导。配置文件包含敏感信息，必须限制文件权限，切勿提交到仓库或粘贴到公开日志。

备份示例（请替换路径和远程名称）：

```bash
bash scripts/备份.sh \
  --source "/data/重要文件" \
  --remote "myremote" \
  --remote-dir "backups" \
  --retain 5 \
  --name-prefix "backup-" \
  --config "/root/.config/rclone/rclone.conf" \
  --log-file "/var/log/rclone-chinese/backup.log"
```

可通过 `--help` 查看参数。也支持 `RCLONE_BACKUP_SOURCE`、`RCLONE_BACKUP_REMOTE`、`RCLONE_BACKUP_REMOTE_DIR`、`RCLONE_BACKUP_RETAIN`、`RCLONE_BACKUP_NAME_PREFIX`、`RCLONE_BACKUP_LOG_FILE` 和 Rclone 通用变量 `RCLONE_CONFIG`。命令行参数优先于对应环境变量。示例见 [配置示例](config/配置示例.conf)。

版本名默认为 `backup-YYYYMMDD-HHMMSS`（北京时间），同一秒发生冲突时追加序号。每个版本是远程目录下的独立文件树，不是压缩包。默认保留最近 5 个通过校验的版本；至少保留 1 个。清理只对当前远程备份根目录下名称符合版本规则的目录执行。

## 支持的云存储类型

本项目使用 Rclone 远程名称，不限制后端。Rclone 支持的类型和配置选项请以 [Rclone 官方文档](https://rclone.org/)为准，例如 MEGA、Google Drive、Microsoft OneDrive、Dropbox、Amazon S3 和 WebDAV。常见服务的调用示例见 [云存储示例](docs/云存储示例.md)。使用前仍需根据官方说明完成授权和配置，并在生产数据上使用前先做小规模测试。

## 恢复与远程检测

检测远程连通性：

```bash
bash scripts/云盘检测.sh myremote /root/.config/rclone/rclone.conf
```

恢复必须指定版本名和一个尚不存在的目标目录；脚本先下载到临时目录并校验，成功后再移动到目标位置：

```bash
bash scripts/恢复.sh myremote backup-20260131-230000 \
  "/data/恢复结果" "/root/.config/rclone/rclone.conf"
```

恢复目录根路径由 `RCLONE_BACKUP_REMOTE_DIR` 指定，默认是 `backups`。恢复脚本不会删除目标已有内容；目标路径必须不存在。恢复期间需确保本地有足够磁盘空间。

## 1Panel 计划任务

1. 确认 Rclone 配置文件由运行计划任务的同一用户读取，且任务用户有本地目录写入/读取权限。
2. 在 1Panel 中创建计划任务，任务类型选择 Shell 脚本（不同版本界面文字可能略有差异），按需设置执行周期和超时时间。
3. 将以下内容作为任务命令，替换实际路径、远程名和备份目录：

   ```bash
   bash /opt/rclone-chinese/scripts/备份.sh \
     --source "/data/重要文件" \
     --remote "myremote" \
     --remote-dir "backups" \
     --retain 5 \
     --config "/root/.config/rclone/rclone.conf"
   ```

4. 先手动执行一次并查看任务日志；确认备份上传、远端验证和保留策略均符合预期后，再启用周期任务。备份时间完全由 1Panel 计划任务控制，脚本不会创建定时任务。
5. 成功时退出码为 `0`；参数、配置、上传、校验或清理失败时返回非零退出码。标准输出为带北京时间时间戳的中文日志，可另用 `--log-file` 保存日志文件。

成功日志示例：

```text
[2026-01-31 23:00:00] [信息] 备份任务开始，时间：2026-01-31 23:00:00
[2026-01-31 23:00:08] [成功] 远程备份验证通过。
[2026-01-31 23:00:10] [成功] 备份任务完成。版本：backup-20260131-230000；文件数：12；目录大小：10240 字节。
```

失败日志示例：

```text
[2026-01-31 23:00:08] [错误] 远程备份验证失败；为保护历史数据，本次不会清理任何旧版本。
```

## 常见问题与故障排查

- **找不到远程名称**：运行 `rclone listremotes`，确认 `--remote` 的值与远程名称一致（不要加冒号）。
- **配置文件不可读取**：检查 `--config` 路径和计划任务运行用户的权限；不要通过提高权限来掩盖不必要的权限配置。
- **连接或上传失败**：运行 `scripts/云盘检测.sh`，检查 DNS、网络、云服务授权状态、远程配额和本地磁盘空间。查看日志中经过凭据字段过滤的 Rclone 错误详情。
- **远端校验失败**：脚本会保留已有版本且停止清理。检查远端是否支持校验、文件是否仍在变化及网络稳定性，然后手动检查远端内容。
- **旧版本未清理**：仅当新版本校验成功、目录列表可读且版本名匹配时才会清理。远端权限不足或列表失败均会安全停止。
- **1Panel 无输出或退出码异常**：使用绝对路径调用 `bash`，确认计划任务用户、环境变量、Rclone 配置路径和超时设置；先在相同用户下手动执行。
- **查看更多**：参阅 [安装指南](docs/安装指南.md)、[配置指南](docs/配置指南.md)、[使用教程](docs/使用教程.md)、[常见问题](docs/常见问题.md) 和 [故障排查](docs/故障排查.md)。

## 安全说明

- 不要把密码、Token、密钥或真实 `rclone.conf` 写入代码、日志或版本控制。
- 脚本不执行用户传入的 Shell 字符串；参数以独立参数传递。备份脚本拒绝将日志或 Rclone 配置文件放在备份源目录内，避免把运行日志或云存储凭据意外上传。Rclone 错误日志会过滤常见凭据字段，但无法保证识别所有第三方后端的自定义敏感格式，请先审阅日志策略。
- 旧版本清理使用 `rclone purge`，只作用于指定远程备份根目录中名称符合当前前缀和时间格式的版本目录；**仍建议先用测试远程验证保留行为**。
- 远端验证不是灾难恢复保证。请建立独立的离线/异地副本，并定期演练恢复。
- 建议保护配置文件权限，例如 `chmod 600 /path/to/rclone.conf`，并仅授予必要权限。

## 参与贡献

欢迎提交问题报告和改进建议。请先阅读 [贡献指南](CONTRIBUTING.md)，提供可复现步骤，删除日志中的账号标识、Token、密钥和私人路径后再公开分享。

## 免责声明

本项目按现状提供，不对数据丢失、服务中断或第三方云存储变更承担保证责任。请在使用前自行审阅脚本、备份重要数据并验证恢复流程。任何破坏性操作前都应确保有独立可用的副本。
