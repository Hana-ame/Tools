#!/bin/bash
# VPS 节点初始化脚本（参考 cloudcone/install.sh、bwh/install.sh 精简而来）
#
# 前置文件（需提前放到 /root，一般从 cloudcone 主 VPS 复制）：
#   ~/.env                         api-pack 运行配置
#   ~/.gh_token                    GitHub API token（避免限流）
#   ~/.config/rclone/rclone.conf   R2 备份凭据（backup.sh 用）
#   ~/azure/{refresh_token,access_token,access,client_secrets.txt,.env}  azure 上传凭据
#
# 纯 IPv6 机器访问 GitHub：脚本会自动安装 Cloudflare WARP 并切到本地 proxy 模式
# （socks5h://127.0.0.1:40000，只开本地端口，不改路由表，不会断 SSH），
# 并把 git 访问 github.com 配置为走该代理，无需再传 HTTP_PROXY。
# 若 WARP 不可用，仍可在执行时传入外部代理兜底：
#   HTTPS_PROXY=http://[2607:f130:0:159::9b8b:826f]:1080 \
#   HTTP_PROXY=$HTTPS_PROXY ALL_PROXY=$HTTPS_PROXY ~/script/vps/install.sh
#
# 用法（在 root 下）：bash ~/script/vps/install.sh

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

# 1. authorized_keys（与 cloudcone/bwh 相同的两把公钥，幂等追加）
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

# 3. 基础依赖
export DEBIAN_FRONTEND=noninteractive
apt update -y && apt upgrade -y
apt install -y git curl sudo socat python3 python3-requests python3-dotenv python3-socks \
    mariadb-server rclone iptables cron ca-certificates lsb-release

# 4. Cloudflare WARP（本地 socks5h 代理，供纯 IPv6 机器访问 GitHub）
WARP_PROXY_PORT=40000
if [ ! -f /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg ]; then
    apt install -y gnupg
    curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg \
        | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
fi
if [ ! -f /etc/apt/sources.list.d/cloudflare-client.list ]; then
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ $(lsb_release -cs) main" \
        > /etc/apt/sources.list.d/cloudflare-client.list
fi
apt update -y
apt install -y cloudflare-warp
systemctl enable --now warp-svc
if ! warp-cli --accept-tos registration show 2>/dev/null | grep -q "Device ID"; then
    warp-cli --accept-tos registration new
fi
warp-cli --accept-tos mode proxy
warp-cli --accept-tos proxy port "$WARP_PROXY_PORT"
warp-cli --accept-tos connect
for i in $(seq 1 20); do
    warp-cli --accept-tos status 2>/dev/null | grep -q Connected && break
    sleep 1
done
echo "warp: $(warp-cli --accept-tos status 2>/dev/null | tr '\n' ' ')"
# 开机兜底：等待网络就绪后确保 WARP 处于 Connected（proxy 模式与端口已由客户端持久化）
cat > /etc/systemd/system/warp-connect.service <<'UNIT'
[Unit]
Description=Connect Cloudflare WARP in proxy mode at boot
After=network-online.target warp-svc.service
Wants=network-online.target warp-svc.service

[Service]
Type=oneshot
ExecStart=/bin/sh -c "sleep 5; for i in $(seq 1 30); do warp-cli --accept-tos status 2>/dev/null | grep -q Connected && exit 0; warp-cli --accept-tos connect >/dev/null 2>&1; sleep 2; done; exit 0"
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable warp-connect.service
# git 仅 github.com 走 WARP；socks5h 让域名解析也在代理端完成
git config --global http.https://github.com.proxy "socks5h://127.0.0.1:${WARP_PROXY_PORT}"

# 5. 拉取/更新本仓库
if [ ! -d ~/script/.git ]; then
    git clone https://github.com/Hana-ame/Tools.git -b script ~/script
fi
git config --global --add safe.directory /root/script
cd ~/script && git pull --ff-only || true

# 6. 杂项：/usr/bin/py 与 reboot.sh 需要的 ~/upload.py
ln -sf "$(command -v python3)" /usr/bin/py
cp -f ~/script/vps/upload.py /root/upload.py

# 7. MariaDB：shijima 库与 kaban 用户（backup.sh / shijima 用）
systemctl enable --now mariadb
mysql <<'SQL'
CREATE DATABASE IF NOT EXISTS shijima CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'kaban'@'localhost' IDENTIFIED BY '__REDACTED__';
ALTER USER 'kaban'@'localhost' IDENTIFIED BY '__REDACTED__';
GRANT ALL PRIVILEGES ON shijima.* TO 'kaban'@'localhost';
FLUSH PRIVILEGES;
SQL

# 8. 从 GitHub Release 下载二进制（api-pack / azure-go）
#    requests 走 WARP 的 socks5h 代理（需要 python3-socks），否则纯 IPv6 下 api.github.com 不可达
WARP_PROXY_URL="socks5h://127.0.0.1:${WARP_PROXY_PORT}"
cd ~
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" \
    python3 ~/script/download_asset.py --repo Hana-ame/api-pack --pattern myapp-linux-amd64 --dest api-pack-new
chmod +x ~/api-pack-new

mkdir -p ~/azure
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" \
    python3 ~/script/download_asset.py --repo Hana-ame/azure-go --pattern azure-linux-amd64 --dest ~/azure/azure.bin
chmod +x ~/azure/azure.bin

# 9. 开机启动：@reboot 跑 vps/startup.sh（不注入 HTTP_PROXY；startup.sh 会拉起 WARP 后再访问 GitHub，
#    失败时回退现有二进制）
NEW_JOB="@reboot sleep 60; ~/script/vps/startup.sh"
(crontab -l 2>/dev/null | grep -vF "~/script/vps/startup.sh" || true; echo "$NEW_JOB") | crontab -

echo "install done. 首次启动可执行: bash ~/script/vps/startup.sh"
