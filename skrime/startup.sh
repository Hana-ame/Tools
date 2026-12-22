#!/bin/bash
journalctl --vacuum-time=2d

# 全脚本日志: 半夜自启动失败的原因,以后有日志可查,不用再猜
exec >> /root/startup.log 2>&1
echo "=== startup.sh start: $(date) ==="

# 每日定时重启（北京时间 04:25 = 服务器时区 UTC 20:25，运行 reboot.sh 先传日志到 R2 再重启）
# 幂等自愈: 旧机器安装时 install.sh 没写过这条, 每次开机确保 crontab 里存在
REBOOT_JOB="25 20 * * * /root/script/skrime/reboot.sh"
if crontab -l 2>/dev/null | grep -qF "$REBOOT_JOB"; then
  echo "cron: 每日定时重启任务已存在 ($(date))"
else
  (crontab -l 2>/dev/null | grep -vF "/root/script/skrime/reboot.sh" || true; echo "$REBOOT_JOB") | crontab -
  echo "cron: 已补加每日定时重启任务: $REBOOT_JOB ($(date))"
fi

# v2ray / shijima / mariadb: vps 上暂不启用，已移除启动项
# net6.sh 已废弃，不再执行（纯 IPv6 直连，无隧道配置需要清理）

# WireProxy (WARP): 本地 socks5h 代理(127.0.0.1:40000, 轻量用户态 WireGuard, 不改路由, 不影响 SSH/出站源地址)
# 保证后续 git clone / download_asset 访问 GitHub 可达; 失败不阻塞, 回退现有文件与二进制
# 不固定 sleep: 拉起后立刻轮询探测代理, 就绪即继续下载; 启动早期网络未就绪则在轮询中重试拉起
WARP_PROXY_URL="socks5h://127.0.0.1:40000"
if ! systemctl is-active --quiet wireproxy; then
  systemctl start wireproxy 2>/dev/null || true
fi
PROXY_READY=0
for i in $(seq 1 60); do
  if curl -fsSL --max-time 2 -x "$WARP_PROXY_URL" https://api.github.com/zen >/dev/null 2>&1; then
    PROXY_READY=1
    break
  fi
  if ! systemctl is-active --quiet wireproxy; then
    systemctl start wireproxy 2>/dev/null || true
  fi
  sleep 0.5
done
git config --global http.https://github.com.proxy "$WARP_PROXY_URL" 2>/dev/null || true
echo "wireproxy ready=$PROXY_READY status=$(systemctl is-active wireproxy 2>/dev/null || echo unknown) $(date)"

cd ~
# w/exhentai: GitHub 经 wireproxy 可达; clone 失败则保留现有 ~/exhentai,不覆盖
rm -rf temp-repo
if timeout 30 git clone --depth 1 --branch master https://github.com/Hana-ame/api-pack.git temp-repo; then
  rm -rf ~/exhentai
  mkdir -p ~/exhentai
  cp -r temp-repo/exhentai/. ~/exhentai/
else
  echo "exhentai 拉取失败(wireproxy 不可用/GitHub 超时),保留现有 ~/exhentai: $(date)"
fi
rm -rf temp-repo

# api-pack: 下载失败/超时不能阻塞启动,回退到现有二进制;下载到 .tmp 再原子换入,避免半截文件
# requests 走 wireproxy socks5h(需 python3-socks), 否则纯 IPv6 下 api.github.com 不可达
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" timeout 45   python3 ~/script/download_asset.py --repo Hana-ame/api-pack --dest api-pack-new.tmp   && mv -f api-pack-new.tmp api-pack-new && chmod +x api-pack-new   || echo "api-pack-new 下载失败/跳过,使用现有二进制: $(date)"
nohup ./api-pack-new > ./nohup.out 2>&1 &

# twitter-pic: vps 不提供 twitter 能力(由 bwh 承担), 保持注释
#cd ~/twitter
#python3 ~/script/download_asset.py --repo Hana-ame/twitter-pic-go --pattern twitter-linux-amd64 --dest twitter.bin && chmod +x twitter.bin
#nohup ./twitter.bin --addr=127.25.9.21:8080 > nohup.out 2>&1 &
#nohup py caller.py > nohup.out 2>&1 &
#nohup py deamon.py > nohup.out 2>&1 &

# azure: 先尝试更新二进制（原子替换）再单次拉起，避免重复启动或 Text file busy
cd ~
if [ -f azure/refresh_token ]; then
  cd azure
  if HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" timeout 45       python3 ~/script/download_asset.py --repo Hana-ame/azure-go --dest azure.bin.tmp; then
    mv -f azure.bin.tmp azure.bin
    chmod +x azure.bin
  else
    rm -f azure.bin.tmp
    echo "azure.bin 下载失败, 用现有二进制启动: $(date)"
  fi
  if [ -x azure.bin ]; then
    nohup ./azure.bin > ./nohup.out 2>&1 &
  fi
  cd ~
fi

sleep 180

~/script/skrime/backup.sh

cd ~/script && git pull
