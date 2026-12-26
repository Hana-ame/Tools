#!/bin/bash
# VPS 节点初始化脚本（参考 cloudcone/install.sh、bwh/install.sh 精简而来）
#
# 前置文件（需提前放到 /root，一般从 cloudcone 主 VPS 复制）：
#   ~/.env                         api-pack 运行配置
#   ~/.gh_token                    GitHub API token（避免限流）
#   ~/.config/rclone/rclone.conf   R2 备份凭据（backup.sh 用）
#   ~/azure/{refresh_token,access_token,access,client_secrets.txt,.env}  azure 上传凭据
#
# 纯 IPv6 机器访问 GitHub：脚本会自动安装轻量级 wireproxy + WARP（约 10-20MB 内存），
# 暴露本地 socks5h://127.0.0.1:40000（及 http://127.0.0.1:40001），不改系统路由表、不断 SSH，
# 并把 git 访问 github.com 配置为走该代理，无需手动传 HTTP_PROXY。
# 全新纯 IPv6 机器首次安装下载 wgcf/wireproxy 时会自动临时借用公共 DNS64/NAT64（下载完即恢复）。
# 若需手动指定外部代理，仍可在执行时传入：
#   HTTPS_PROXY=http://[2607:f130:0:159::9b8b:826f]:1080 \
#   HTTP_PROXY=$HTTPS_PROXY ALL_PROXY=$HTTPS_PROXY bash ~/script/skrime/install.sh
#
# 用法（在 root 下）：bash ~/script/skrime/install.sh

set -e

cd ~

# 0. 读取 ~/.env（存在则导出，供后续 python 脚本使用）
DOTENV_FILE="$HOME/.env"
if [ -f "$DOTENV_FILE" ]; then
    echo "Loading variables from $DOTENV_FILE..."
    while IFS= read -r line || [ -n "$line" ]; do
        [[ $line =~ ^#.* ]] || [[ -z $line ]] && continue
        export "$line"
    done < "$DOTENV_FILE"
else
    echo "WARN: $DOTENV_FILE not found (api-pack/azure 可能需要它)"
fi

# 1. authorized_keys（与 cloudcone/bwh 相同的三把公钥，幂等追加）
mkdir -p ~/.ssh
chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
while IFS= read -r key; do
    [ -z "$key" ] && continue
    grep -qxF "$key" ~/.ssh/authorized_keys || echo "$key" >> ~/.ssh/authorized_keys
done <<'KEYS'
ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCwF4AUmXUJ6eC14jNfe6gTBV3iYvMr6RHuCt356KbuWX/EeVjqNRmTIFam72gfwIUYIJKhekCg4qGwWEetUeFo5Cv2/cGxdd+UfwTSHwEos2jdNFXXlpgLhn/R6c4deuUvXhrfnRI224M9aQZd2SC0Jy1ORC2C1RVp0+u64ZPcHDpbgO/SMVE4JbrEdsTN9wYBqAhAb19TxyPkshsQ5mcDuRWh0a1zi9hmefa7tBHrwAweih3wX+BNij+kBChJrfXQuiw30BGP5XEP4V4bfqiosgqoLJQ4jH7qFQOchABPZ7gR4eHe5/dftv4Y7GUa/gtxzpczYi6YmidwZTaIkv5ZJMNG9wmSOUZLKCSv+qMM5LWLE8VYDVTMN7SMSmBGVqgQnHK6OqOqrPuBvHY+oiKUf8YTb7yX49XLyiGO9K80y3io4IqUTfAAvC0k0N+dKxUCGy0V5BmovwLrrbwq84e+SzUEd1jRliPko4EgiNIcBnuQObbEQa6JsppJL4QasFH/U5tOXGCWkU+cD/mAVykwHe+uKbuc+nvnHkKNh40XSoXVHWwpqWHllp+4o26Kjr8WC0TmoiJ/FmlBgGMSk/P7bLoy8pydQOyt+DIUpBWF85vnKcxkeRZC31EpvmDveZ7V4TOSaGbc0+j9ApWVH2WJGZBRNqzA9rtUOId0T5quDw== luminovoez@gmail.com
ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDMdcbLQK62FfDMNo1wjAgw6VlUugmxBrID+ijeHnxRhwMA6Ld/yjQ0Ean338wJoLq7GmfuTlsMocmCVubKNDnG0nyg4M8jkklTZZ76aYp0bAzufqXmkItWMU3uyqWyQDEqJdVKc1OEOY4JGaD+47y7nLWzlsOY0DwBW6BvQrA425fQPhi75KLPn5VBHniikhxoNZdSkywZ+2+4j1eoCpSK+3oRKG3TqdoPONZCjLRJxlgQ9kTgp4BJbBRBSFIv+uXYoNtv/k0B80QK5rIiy6xuns0McQUOfQ/GdyZXt8PNw2YcyqS+u+YkFl32EovPjMP1UB+XjswDvgMtgDep18wN
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINTaaHWP9wI728zImSF4QfquBZaQ7Qzofz4GczRmw9rz cloudcone.moonchan.xyz 20261222
KEYS

# 2. 禁用密码登录（兼容 Debian 12 的 sshd_config.d drop-in，00-*.conf 里的 yes 优先级更高）
sed -i -E 's/^#?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i -E 's/^#?KbdInteractiveAuthentication.*/KbdInteractiveAuthentication no/' /etc/ssh/sshd_config
sed -i -E 's/^#?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' /etc/ssh/sshd_config
for f in /etc/ssh/sshd_config.d/*.conf; do
    [ -f "$f" ] || continue
    sed -i -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]+yes/PasswordAuthentication no/; s/^[[:space:]]*KbdInteractiveAuthentication[[:space:]]+yes/KbdInteractiveAuthentication no/; s/^[[:space:]]*ChallengeResponseAuthentication[[:space:]]+yes/ChallengeResponseAuthentication no/' "$f"
done
if sshd -t; then
    systemctl reload ssh || true
fi

# 3. 基础依赖（mariadb 暂不需要，已从依赖中移除）
export DEBIAN_FRONTEND=noninteractive
apt update -y && apt upgrade -y
apt install -y git curl sudo socat python3 python3-requests python3-dotenv python3-socks \
    rclone iptables cron ca-certificates tar

# 4. WireProxy + WARP（轻量本地 socks5h/http 代理，替代高内存的官方 warp-svc）
WARP_PROXY_PORT=40000
WARP_HTTP_PORT=40001
WARP_PROXY_URL="socks5h://127.0.0.1:${WARP_PROXY_PORT}"

ARCH=$(uname -m)
case "$ARCH" in
    x86_64)  GO_ARCH="amd64" ;;
    aarch64) GO_ARCH="arm64" ;;
    *) echo "ERROR: unsupported arch: $ARCH"; exit 1 ;;
esac

# 纯 IPv6 首次引导辅助：下载 wgcf / wireproxy 时若直连 github.com 不可达，
# 优先复用已有本地代理，否则临时切换公共 DNS64/NAT64（nat64.net），下载完立即恢复
RESOLV_BAK=""
restore_resolv() {
    if [ -n "$RESOLV_BAK" ] && [ -e "$RESOLV_BAK" -o -L "$RESOLV_BAK" ]; then
        rm -f /etc/resolv.conf
        mv -f "$RESOLV_BAK" /etc/resolv.conf
        RESOLV_BAK=""
    fi
}
trap restore_resolv EXIT

if [ ! -x /usr/local/bin/wgcf ] || [ ! -x /usr/local/bin/wireproxy ]; then
    DL_CURL_ARGS=(-fsSL)
    if [ -n "${HTTPS_PROXY:-}${ALL_PROXY:-}" ]; then
        : # 直接使用外部传入的代理环境变量
    elif curl -fsSL --max-time 5 https://github.com >/dev/null 2>&1; then
        : # 当前网络可直接访问 github.com
    elif curl -fsSL --max-time 5 -x "$WARP_PROXY_URL" https://github.com >/dev/null 2>&1; then
        # 复用旧 warp-svc 或已有 wireproxy
        DL_CURL_ARGS+=(-x "$WARP_PROXY_URL")
    else
        echo "Pure IPv6 bootstrap: temporarily using nat64.net DNS64 to fetch wgcf & wireproxy..."
        RESOLV_BAK="/tmp/resolv.conf.bak.$$"
        cp -a /etc/resolv.conf "$RESOLV_BAK"
        rm -f /etc/resolv.conf
        cat > /etc/resolv.conf <<'DNS64'
nameserver 2a00:1098:2c::1
nameserver 2a01:4f9:c010:3f02::1
nameserver 2a01:4f8:c2c:123f::1
DNS64
    fi

    # 通过 releases/latest 302 跳转拿最新版本号，避免触发 GitHub API 匿名限流
    if [ ! -x /usr/local/bin/wgcf ]; then
        WGCF_TAG=$(curl "${DL_CURL_ARGS[@]}" -I -o /dev/null -w '%{url_effective}' \
            https://github.com/ViRb3/wgcf/releases/latest | sed 's|.*/||')
        curl "${DL_CURL_ARGS[@]}" \
            "https://github.com/ViRb3/wgcf/releases/download/${WGCF_TAG}/wgcf_${WGCF_TAG#v}_linux_${GO_ARCH}" \
            -o /usr/local/bin/wgcf
        chmod +x /usr/local/bin/wgcf
    fi

    if [ ! -x /usr/local/bin/wireproxy ]; then
        WP_TAG=$(curl "${DL_CURL_ARGS[@]}" -I -o /dev/null -w '%{url_effective}' \
            https://github.com/windtf/wireproxy/releases/latest | sed 's|.*/||')
        curl "${DL_CURL_ARGS[@]}" \
            "https://github.com/windtf/wireproxy/releases/download/${WP_TAG}/wireproxy_linux_${GO_ARCH}.tar.gz" \
            | tar -xz -C /usr/local/bin wireproxy
        chmod +x /usr/local/bin/wireproxy
    fi

    restore_resolv
fi

# 若此前装过官方 cloudflare-warp，先停掉并清理以释放 40000 端口和 ~215MB 内存
if systemctl list-unit-files 2>/dev/null | grep -q '^warp-connect\.service'; then
    systemctl disable --now warp-connect.service 2>/dev/null || true
    rm -f /etc/systemd/system/warp-connect.service
fi
if systemctl list-unit-files 2>/dev/null | grep -q '^warp-svc\.service'; then
    systemctl disable --now warp-svc 2>/dev/null || true
fi
if dpkg -s cloudflare-warp >/dev/null 2>&1; then
    apt purge -y cloudflare-warp || true
    rm -f /etc/apt/sources.list.d/cloudflare-client.list /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
fi

# 注册并生成 WARP WireGuard 配置（幂等；api.cloudflareclient.com 原生支持 IPv6）
mkdir -p /etc/wireproxy
cd /etc/wireproxy
if [ ! -f /etc/wireproxy/wgcf-account.toml ]; then
    wgcf register --accept-tos
fi
if [ ! -f /etc/wireproxy/wgcf-profile.conf ]; then
    wgcf generate
fi
# 强制使用 Cloudflare IPv6 Endpoint，确保纯 IPv6 机器直连建隧道
sed -i 's|^Endpoint = .*|Endpoint = [2606:4700:d0::a29f:c001]:2408|' /etc/wireproxy/wgcf-profile.conf
cd ~

cat > /etc/wireproxy/wireproxy.conf <<EOF
WGConfig = /etc/wireproxy/wgcf-profile.conf

[Socks5]
BindAddress = 127.0.0.1:${WARP_PROXY_PORT}

[http]
BindAddress = 127.0.0.1:${WARP_HTTP_PORT}
EOF

cat > /etc/systemd/system/wireproxy.service <<'UNIT'
[Unit]
Description=WireProxy WARP Local Proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=GOMEMLIMIT=32MiB
ExecStart=/usr/local/bin/wireproxy -c /etc/wireproxy/wireproxy.conf
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now wireproxy
for i in $(seq 1 20); do
    if curl -fsSL --max-time 3 -x "$WARP_PROXY_URL" https://api.github.com/zen >/dev/null 2>&1; then
        break
    fi
    sleep 1
done
echo "wireproxy: $(systemctl is-active wireproxy 2>/dev/null || echo unknown)"

# git 仅 github.com 走 wireproxy；socks5h 让域名解析也在代理端完成
git config --global http.https://github.com.proxy "$WARP_PROXY_URL"

# 5. 拉取/更新本仓库
if [ ! -d ~/script/.git ]; then
    git clone https://github.com/Hana-ame/Tools.git -b script ~/script
fi
git config --global --add safe.directory /root/script
cd ~/script && git pull --ff-only || true

# 6. 杂项：/usr/bin/py 与 reboot.sh 需要的 ~/upload.py
ln -sf "$(command -v python3)" /usr/bin/py
cp -f ~/script/skrime/upload.py /root/upload.py

# 7. MariaDB：暂不需要（节省 ~140MB 内存），若已有实例则停用；需要时再取消注释
systemctl disable --now mariadb 2>/dev/null || true
# apt install -y mariadb-server
# systemctl enable --now mariadb
# mysql <<'SQL'
# CREATE DATABASE IF NOT EXISTS shijima CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
# CREATE USER IF NOT EXISTS 'kaban'@'localhost' IDENTIFIED BY '${KABAN_PWD}';
# ALTER USER 'kaban'@'localhost' IDENTIFIED BY '${KABAN_PWD}';
# GRANT ALL PRIVILEGES ON shijima.* TO 'kaban'@'localhost';
# FLUSH PRIVILEGES;
# SQL

# 8. 从 GitHub Release 下载二进制（api-pack / azure-go）
#    requests 走 wireproxy 的 socks5h 代理（需要 python3-socks），否则纯 IPv6 下 api.github.com 不可达
cd ~
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" \
    python3 ~/script/download_asset.py --repo Hana-ame/api-pack --pattern myapp-linux-amd64 --dest api-pack-new
chmod +x ~/api-pack-new

mkdir -p ~/azure
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" \
    python3 ~/script/download_asset.py --repo Hana-ame/azure-go --pattern azure-linux-amd64 --dest ~/azure/azure.bin
chmod +x ~/azure/azure.bin

# 9. 开机启动 + 每日定时重启（幂等写入 root crontab，并打印校验结果）
#    - @reboot 跑 skrime/startup.sh（它会确保 wireproxy 就绪后再访问 GitHub，失败时回退现有二进制）
#    - 每日北京时间 04:25（服务器时区 UTC，对应 20:25）跑 reboot.sh：先上传日志到 R2 再重启
NEW_JOB="@reboot ~/script/skrime/startup.sh"
if crontab -l 2>/dev/null | grep -qF "$NEW_JOB"; then
    echo "cron: 开机启动任务已存在"
else
    (crontab -l 2>/dev/null | grep -vF "~/script/skrime/startup.sh" || true; echo "$NEW_JOB") | crontab -
    echo "cron: 已加入开机启动任务"
fi

REBOOT_JOB="25 20 * * * /root/script/skrime/reboot.sh"
if crontab -l 2>/dev/null | grep -qF "$REBOOT_JOB"; then
    echo "cron: 每日定时重启任务已存在"
else
    (crontab -l 2>/dev/null | grep -vF "/root/script/skrime/reboot.sh" || true; echo "$REBOOT_JOB") | crontab -
    echo "cron: 已加入每日定时重启任务（北京时间 04:25）"
fi
crontab -l | grep -F "skrime/" || echo "WARN: crontab 中未找到 skrime 任务"

# journald：只保留最近 2 天日志，限制总量 200M（幂等）
if command -v systemctl >/dev/null 2>&1 && command -v journalctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/99-retention.conf <<'JOURNALD'
[Journal]
MaxRetentionSec=2day
MaxFileSec=1day
SystemMaxUse=200M
SystemKeepFree=500M
JOURNALD
    systemctl restart systemd-journald || true
    journalctl --rotate || true
    journalctl --vacuum-time=2d || true
fi

echo "install done. 首次启动可执行: bash ~/script/skrime/startup.sh"
