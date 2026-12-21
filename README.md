# Tools (`script` 分支)

个人多节点 VPS / WSL / Termux 运维与工具脚本集合，通常克隆到各机器的 `~/script`。

## 目录结构

| 目录 / 文件 | 用途 |
| :--- | :--- |
| `vps/` | 原 VPS 节点（vps.moonchan.xyz）完整脚本：`install.sh`、`startup.sh`、`net6.sh`、`backup.sh`、`reboot.sh`、`ssh.sh`、`upload.py`；保留 v2ray/shijima/stalker/azure/api-pack + MariaDB，直连 GitHub（不装 WARP/wireproxy） |
| `skrime/` | 新版纯 IPv6 VPS 节点脚本：`install.sh`（wireproxy + WARP，无需 MariaDB）、`startup.sh`、`backup.sh`、`reboot.sh`、`upload.py` |
| `bwh/` | 搬瓦工节点脚本（`twitter-pic`、`api-pack`） |
| `cloudcone/` | CloudCone 主节点脚本（`chatto`、`3x-ui`、`api-pack`、`azure`） |
| `ssh/` | 经 SOCKS 代理的统一 SSH/SCP 封装（`ssh.sh`、`vps.sh`、`bwh.sh`、`cloudcone.sh`、`lzc.sh`、`remote_run_guide.md`） |
| `wsl/` | WSL 本地辅助脚本（`acme.sh`；环境变量统一使用根目录 `env.source`） |
| `termux/` | Android Termux 初始化脚本 |
| `tools/` | 独立通用小工具：`bili-subtitle.py`、`download_release.py`、`forward.py`、`hostswitch.sh`、`kill_process.sh`、`release.sh`、`update_cookie.sh` |
| `legacy/` | 已废弃或 VimCrypt 加密的历史文件归档（`install.sh.vimcrypt`、`acme.conf`、`proxy_rtmp.sh`、`vps-net6.sh`、`vps-ssh.sh`） |

### 根目录保留文件（供各节点 `~/script/...` 路径兼容）

- `download_asset.py`：各节点通用的 GitHub Release 资产下载脚本
- `env.source`：WSL/本地代理环境变量（`. ~/script/env.source`）
- `scp.sh`：经 SOCKS 代理的 `scp` 封装
- `authorized_keys`：SSH 公钥集合
- `nginx-reload.sh`、`tree.sh`、`3x-ui.compose.yml`：被 `cloudcone/install.sh` 软链或引用的基础文件

## 常用入口

- **原 VPS 节点首次初始化**（保留既有服务，直连 GitHub，不装 WARP）：
  ```bash
  bash ~/script/vps/install.sh
  ```
- **手动触发原 VPS 启动流程**：
  ```bash
  bash ~/script/vps/startup.sh
  ```
- **skrime 节点（纯 IPv6）首次初始化 / 迁移到 wireproxy**：
  ```bash
  bash ~/script/skrime/install.sh
  ```
  会自动安装轻量 `wireproxy` + WARP（约 10–20 MB 内存，监听 `127.0.0.1:40000` SOCKS5 / `127.0.0.1:40001` HTTP），不修改系统路由表；首次在纯 IPv6 环境下载 `wgcf`/`wireproxy` 时临时借用 `nat64.net` DNS64 并在完成后自动恢复 `/etc/resolv.conf`。
- **手动触发 skrime 节点启动流程**：
  ```bash
  bash ~/script/skrime/startup.sh
  ```
- **通过代理连接节点**：
  ```bash
  ~/script/ssh/vps.sh
  ~/script/ssh/bwh.sh
  ~/script/ssh/cloudcone.sh
  ```
