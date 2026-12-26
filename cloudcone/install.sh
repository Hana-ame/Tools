#!/bin/bash

# # 确保~/.ssh目录存在
# mkdir -p ~/.ssh
# chmod 700 ~/.ssh
# # 将GitHub的主机密钥添加到已知主机文件
# ssh-keyscan github.com >> $KNOWN_HOSTS_FILE
# # azure
# mkdir -p ~/azure/ && curl -L https://upload.moonchan.xyz/REPLACE_WITH_FILE_ID/azure_tokens.tar.gz | tar -xz -C ~/azure/
# # rclone
# mkdir -p ~/.config/rclone/ && curl -L https://upload.moonchan.xyz/REPLACE_WITH_FILE_ID/rclone.conf >  ~/.config/rclone/rclone.conf
# curl https://upload.moonchan.xyz/REPLACE_WITH_FILE_ID/.env > .env
# git clone git@github.com:Hana-ame/Tools.git -b script
# ~/script/cloudcone/install.sh


# Stop on any error
set -e

# 0. Load .env file
DOTENV_FILE="$HOME/.env"

if [ -f "$DOTENV_FILE" ]; then
    echo "Loading variables from $DOTENV_FILE..."
    while IFS= read -r line || [ -n "$line" ]; do
        # Skip lines starting with # or empty lines
        [[ $line =~ ^#.* ]] || [[ -z $line ]] && continue
        # Export the variable
        export "$line"
    done < "$DOTENV_FILE"
else
    echo "Error: .env file not found at $DOTENV_FILE"
    exit 1
fi

# install ssh
echo "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCwF4AUmXUJ6eC14jNfe6gTBV3iYvMr6RHuCt356KbuWX/EeVjqNRmTIFam72gfwIUYIJKhekCg4qGwWEetUeFo5Cv2/cGxdd+UfwTSHwEos2jdNFXXlpgLhn/R6c4deuUvXhrfnRI224M9aQZd2SC0Jy1ORC2C1RVp0+u64ZPcHDpbgO/SMVE4JbrEdsTN9wYBqAhAb19TxyPkshsQ5mcDuRWh0a1zi9hmefa7tBHrwAweih3wX+BNij+kBChJrfXQuiw30BGP5XEP4V4bfqiosgqoLJQ4jH7qFQOchABPZ7gR4eHe5/dftv4Y7GUa/gtxzpczYi6YmidwZTaIkv5ZJMNG9wmSOUZLKCSv+qMM5LWLE8VYDVTMN7SMSmBGVqgQnHK6OqOqrPuBvHY+oiKUf8YTb7yX49XLyiGO9K80y3io4IqUTfAAvC0k0N+dKxUCGy0V5BmovwLrrbwq84e+SzUEd1jRliPko4EgiNIcBnuQObbEQa6JsppJL4QasFH/U5tOXGCWkU+cD/mAVykwHe+uKbuc+nvnHkKNh40XSoXVHWwpqWHllp+4o26Kjr8WC0TmoiJ/FmlBgGMSk/P7bLoy8pydQOyt+DIUpBWF85vnKcxkeRZC31EpvmDveZ7V4TOSaGbc0+j9ApWVH2WJGZBRNqzA9rtUOId0T5quDw== luminovoez@gmail.com" >>  ~/.ssh/authorized_keys
echo "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDMdcbLQK62FfDMNo1wjAgw6VlUugmxBrID+ijeHnxRhwMA6Ld/yjQ0Ean338wJoLq7GmfuTlsMocmCVubKNDnG0nyg4M8jkklTZZ76aYp0bAzufqXmkItWMU3uyqWyQDEqJdVKc1OEOY4JGaD+47y7nLWzlsOY0DwBW6BvQrA425fQPhi75KLPn5VBHniikhxoNZdSkywZ+2+4j1eoCpSK+3oRKG3TqdoPONZCjLRJxlgQ9kTgp4BJbBRBSFIv+uXYoNtv/k0B80QK5rIiy6xuns0McQUOfQ/GdyZXt8PNw2YcyqS+u+YkFl32EovPjMP1UB+XjswDvgMtgDep18wN" >>  ~/.ssh/authorized_keys
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINTaaHWP9wI728zImSF4QfquBZaQ7Qzofz4GczRmw9rz cloudcone.moonchan.xyz 20261222" >>  ~/.ssh/authorized_keys

# 1. 禁用密码验证
sudo sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config

# 2. 禁用挑战响应验证（防止备用密码登录方式）
sudo sed -i 's/^#\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' /etc/ssh/sshd_config
sudo sed -i 's/^#\?KbdInteractiveAuthentication.*/KbdInteractiveAuthentication no/' /etc/ssh/sshd_config

cd ~;

# install
apt update -y && apt upgrade -y
apt install socat -y

# uniohost WireGuard IPv6 transit (/56 2a0c:b641:f7c:f100::/56; 隧道地址 2a0c:b641:f7d:1fe::2/64, 网关 2a0c:b641:f7d:1fe::1)
# 配置来自 uniohost 面板 link 259 (dus1); 私钥不入库, 只放 /root/.env 的 UNIOHOST_PRIVATE_KEY。
# 面板写的是 MTU 1420, 但本机 eth0 mtu=1350(startup.sh), WG over IPv4 开销 60 -> 1290, 取 1280。
# 默认 IPv6 出口仍是 eth0 原生的三个地址: Table=off, wg-quick 不接管默认路由; 只有源地址属于 /56 的流量按源策略路由走 table 100 -> uniohost。
apt install wireguard-tools -y
if [ ! -f /etc/wireguard/uniohost.conf ] && [ -n "${UNIOHOST_PRIVATE_KEY:-}" ]; then
    mkdir -p /etc/wireguard
    ( umask 077; cat > /etc/wireguard/uniohost.conf <<EOF
[Interface]
PrivateKey = ${UNIOHOST_PRIVATE_KEY}
Address = 2a0c:b641:f7d:1fe::2/64, 2a0c:b641:f7c:f100::1/128
MTU = 1280
Table = off
PostUp = ip -6 addr change 2a0c:b641:f7d:1fe::2/64 dev %i preferred_lft 0; ip -6 route add unreachable 2a0c:b641:f7c:f100::/56; ip -6 route add default dev %i table 100; ip -6 rule add from 2a0c:b641:f7c:f100::/56 lookup 100 pref 100
PostDown = ip -6 rule del from 2a0c:b641:f7c:f100::/56 lookup 100 pref 100 2>/dev/null || true; ip -6 route del default dev %i table 100 2>/dev/null || true; ip -6 route del unreachable 2a0c:b641:f7c:f100::/56 2>/dev/null || true

[Peer]
PublicKey = v5wNGSIPERxKxUfeUBI5SAiv2S7f5EF4j8MIjhpmnQE=
Endpoint = 194.28.99.217:51259
AllowedIPs = ::/0
PersistentKeepalive = 25
EOF
    )
fi
if [ -f /etc/wireguard/uniohost.conf ]; then
    chmod 600 /etc/wireguard/uniohost.conf
    systemctl enable --now wg-quick@uniohost
fi

# WireProxy + WARP (轻量本地 socks5h/http 代理: 127.0.0.1:40000 / 127.0.0.1:40001, 用户态 WireGuard, 不改路由)
# cloudcone 有 IPv4 出口, Endpoint 用 WARP 的 IPv4 地址 162.159.192.1:2408 (IPv6 endpoint 在本机握手不通)
ARCH=$(uname -m)
case "$ARCH" in
    x86_64)  GO_ARCH="amd64" ;;
    aarch64) GO_ARCH="arm64" ;;
    *) echo "ERROR: unsupported arch: $ARCH"; exit 1 ;;
esac
if [ ! -x /usr/local/bin/wgcf ]; then
    WGCF_TAG=$(curl -fsSL -I -o /dev/null -w '%{url_effective}' https://github.com/ViRb3/wgcf/releases/latest | sed 's|.*/||')
    curl -fsSL "https://github.com/ViRb3/wgcf/releases/download/${WGCF_TAG}/wgcf_${WGCF_TAG#v}_linux_${GO_ARCH}" -o /usr/local/bin/wgcf
    chmod +x /usr/local/bin/wgcf
fi
if [ ! -x /usr/local/bin/wireproxy ]; then
    WP_TAG=$(curl -fsSL -I -o /dev/null -w '%{url_effective}' https://github.com/windtf/wireproxy/releases/latest | sed 's|.*/||')
    curl -fsSL "https://github.com/windtf/wireproxy/releases/download/${WP_TAG}/wireproxy_linux_${GO_ARCH}.tar.gz" | tar -xz -C /usr/local/bin wireproxy
    chmod +x /usr/local/bin/wireproxy
fi
mkdir -p /etc/wireproxy && chmod 700 /etc/wireproxy
cd /etc/wireproxy
if [ ! -f /etc/wireproxy/wgcf-account.toml ]; then
    wgcf register --accept-tos
fi
if [ ! -f /etc/wireproxy/wgcf-profile.conf ]; then
    wgcf generate
fi
sed -i 's|^Endpoint = .*|Endpoint = 162.159.192.1:2408|' /etc/wireproxy/wgcf-profile.conf
chmod 600 /etc/wireproxy/wgcf-account.toml /etc/wireproxy/wgcf-profile.conf
cd ~
cat > /etc/wireproxy/wireproxy.conf <<'WPCONF'
WGConfig = /etc/wireproxy/wgcf-profile.conf

[Socks5]
BindAddress = 127.0.0.1:40000

[http]
BindAddress = 127.0.0.1:40001
WPCONF
chmod 600 /etc/wireproxy/wireproxy.conf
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
    curl -fsSL --max-time 3 -x socks5h://127.0.0.1:40000 https://api.github.com/zen >/dev/null 2>&1 && break
    sleep 1
done
echo "wireproxy: $(systemctl is-active wireproxy 2>/dev/null || echo unknown)"

# acme.sh
curl https://get.acme.sh | sh -s email=luminovoez@gmail.com
alias acme.sh="/root/.acme.sh/acme.sh"
acme.sh --issue --dns dns_cf -d moonchan.xyz -d *.moonchan.xyz
acme.sh --issue --dns dns_cf -d 810114.xyz -d *.810114.xyz
acme.sh --issue --standalone -d moonchan.publicvm.com


# add startup.sh
cd ~;
# Pre-set nano as the selected editor to satisfy the system check
echo 'SELECTED_EDITOR="/usr/bin/nano"' > ~/.selected_editor
NEW_JOB="@reboot sleep 60;~/script/cloudcone/startup.sh";
(crontab -l 2>/dev/null | grep -vF "$NEW_JOB"; echo "$NEW_JOB") | crontab -;

# nginx
apt install nginx -y
cd /etc && rm -rf nginx && git clone https://github.com/Hana-ame/nginx.git -b cloudcone nginx && cd nginx;
ln -s ~/script/nginx-reload.sh reload.sh;

apt install mariadb-server -y

# 顺手的事
cd ~ && ln -s ~/script/tree.sh;

apt install python3 -y
apt install python3-dotenv -y
apt install python3-requests -y

# rclone
curl https://rclone.org/install.sh | bash

# docker
curl -fsSL https://get.docker.com | sh

# 3x-ui
mkdir ~/3x-ui/ -p && cd ~/3x-ui/
cp ~/script/3x-ui.compose.yml compose.yml
docker compose up -d

# azure
mkdir /var/www/upload -p && cd /var/www/upload 
curl https://upload.moonchan.xyz/ > index.html
curl https://upload.moonchan.xyz/sw.js > sw.js
curl https://upload.moonchan.xyz/manifest.json > manifest.json


source ~/script/cloudcone/startup.sh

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
