#!/bin/bash
# 原 VPS 节点初始化脚本（vps.moonchan.xyz）
# 保留原有服务：stalker.sh / v2ray / shijima / azure / api-pack + MariaDB；
# 不安装且不修改任何 systemd service（不引入 WARP / wireproxy），GitHub 直连。
#
# 前置文件（需提前放到 /root，一般从 cloudcone 主 VPS 复制）：
#   ~/.env                         api-pack 运行配置
#   ~/.gh_token                    GitHub API token（避免限流）
#   ~/.config/rclone/rclone.conf   R2 备份凭据（backup.sh 用）
#   ~/azure/{refresh_token,access_token,access,client_secrets.txt,.env}  azure 上传凭据
#   ~/stalker.sh、~/shijima、~/azure/azure.bin  节点自有文件（不在本仓库，需手动放置）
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

# 3. 基础依赖（旧节点需要 mariadb-server、net-tools(ifconfig 供 net6.sh)）
export DEBIAN_FRONTEND=noninteractive
apt update -y && apt upgrade -y
apt install -y git curl sudo socat python3 python3-requests python3-dotenv \
    mariadb-server rclone iptables cron ca-certificates lsb-release net-tools

# 4. 拉取/更新本仓库
if [ ! -d ~/script/.git ]; then
    git clone https://github.com/Hana-ame/Tools.git -b script ~/script
fi
git config --global --add safe.directory /root/script
cd ~/script && git pull --ff-only || true

# 5. 杂项：/usr/bin/py 与 reboot.sh 需要的 ~/upload.py
ln -sf "$(command -v python3)" /usr/bin/py
cp -f ~/script/vps/upload.py /root/upload.py

# 6. MariaDB：shijima 库与 kaban 用户（backup.sh / shijima 用）
systemctl enable --now mariadb
KABAN_PWD="$(cat /root/.mariadb_backup_pwd 2>/dev/null)"
if [ -n "$KABAN_PWD" ]; then
mysql <<SQL
CREATE DATABASE IF NOT EXISTS shijima CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'kaban'@'localhost' IDENTIFIED BY '${KABAN_PWD}';
ALTER USER 'kaban'@'localhost' IDENTIFIED BY '${KABAN_PWD}';
GRANT ALL PRIVILEGES ON shijima.* TO 'kaban'@'localhost';
FLUSH PRIVILEGES;
SQL
else
    echo "WARN: /root/.mariadb_backup_pwd 缺失，跳过 kaban 用户初始化"
fi

# 7. 从 GitHub Release 下载二进制（api-pack / azure-go，直连；失败不中断，保留现有二进制）
cd ~
if timeout 180 python3 ~/script/download_asset.py --repo Hana-ame/api-pack --pattern myapp-linux-amd64 --dest api-pack-new.tmp; then
    mv -f api-pack-new.tmp api-pack-new
    chmod +x api-pack-new
else
    rm -f api-pack-new.tmp
    echo "WARN: api-pack-new 下载失败，保留现有二进制"
fi

mkdir -p ~/azure
if timeout 180 python3 ~/script/download_asset.py --repo Hana-ame/azure-go --pattern azure-linux-amd64 --dest ~/azure/azure.bin.tmp; then
    mv -f ~/azure/azure.bin.tmp ~/azure/azure.bin
    chmod +x ~/azure/azure.bin
else
    rm -f ~/azure/azure.bin.tmp
    echo "WARN: azure.bin 下载失败，保留现有二进制"
fi

# 8. 开机启动：@reboot 跑 vps/startup.sh（幂等；无 crontab 时不报错）
NEW_JOB="@reboot sleep 60; ~/script/vps/startup.sh"
(crontab -l 2>/dev/null | grep -vF "~/script/vps/startup.sh" || true; echo "$NEW_JOB") | crontab -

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

echo "install done. 首次启动可执行: bash ~/script/vps/startup.sh"
