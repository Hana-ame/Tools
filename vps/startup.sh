journalctl --vacuum-time=2d

# 全脚本日志: 半夜自启动失败的原因,以后有日志可查,不用再猜
exec >> /root/startup.log 2>&1
echo "=== startup.sh start: $(date) ==="

# v2ray / shijima: vps 上不安装，已移除启动项

# azure
cd ./azure/
nohup ./azure.bin > nohup.out 2>&1 &

sleep 10;
# net6.sh 已废弃，不再执行（纯 IPv6 直连，无隧道配置需要清理）

# Cloudflare WARP: 本地 socks5h 代理(127.0.0.1:40000, proxy 模式, 不改路由, 不影响 SSH/出站源地址)
# 保证后续 git clone / download_asset 访问 GitHub 可达; 失败不阻塞, 回退现有文件与二进制
WARP_PROXY_URL="socks5h://127.0.0.1:40000"
systemctl start warp-svc 2>/dev/null || true
if ! warp-cli --accept-tos status 2>/dev/null | grep -q "Connected"; then
  warp-cli --accept-tos connect >/dev/null 2>&1 || true
  for i in $(seq 1 20); do
    warp-cli --accept-tos status 2>/dev/null | grep -q "Connected" && break
    sleep 1
  done
fi
git config --global http.https://github.com.proxy "$WARP_PROXY_URL" 2>/dev/null || true
echo "warp status: $(warp-cli --accept-tos status 2>/dev/null | tr '\n' ' ') $(date)"

cd ~
# w/exhentai: GitHub 经 WARP 可达; clone 失败则保留现有 ~/exhentai,不覆盖
rm -rf temp-repo
if timeout 30 git clone --depth 1 --branch master https://github.com/Hana-ame/api-pack.git temp-repo; then
  rm -rf ~/exhentai
  mkdir -p ~/exhentai
  cp -r temp-repo/exhentai/. ~/exhentai/
else
  echo "exhentai 拉取失败(WARP 不可用/GitHub 超时),保留现有 ~/exhentai: $(date)"
fi
rm -rf temp-repo
# api-pack: 下载失败/超时不能阻塞启动,回退到现有二进制;下载到 .tmp 再原子换入,避免半截文件
# (坑: 之前 download_asset.py 一次瞬时失败导致 && 断链,整个 api-pack 没起来,且 cron 无日志)
# requests 走 WARP socks5h(需 python3-socks), 否则纯 IPv6 下 api.github.com 不可达
HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" timeout 45 python3 ~/script/download_asset.py --repo Hana-ame/api-pack --dest api-pack-new.tmp && mv -f api-pack-new.tmp api-pack-new && chmod +x api-pack-new || echo "api-pack-new 下载失败/跳过,使用现有二进制: $(date)"
nohup ./api-pack-new > ./nohup.out 2>&1 &

# twitter-pic: vps 不提供 twitter 能力(由 bwh 承担), 保持注释
#cd ~/twitter
#python3 ~/script/download_asset.py --repo Hana-ame/twitter-pic-go --pattern twitter-linux-amd64 --dest twitter.bin && chmod +x twitter.bin;
#nohup ./twitter.bin --addr=127.25.9.21:8080 > nohup.out 2>&1  &
#nohup py caller.py > nohup.out 2>&1  &
#nohup py deamon.py > nohup.out 2>&1 &

# azure
cd ~;
if [ -f azure/refresh_token ]; then
  cd azure
  if HTTPS_PROXY="$WARP_PROXY_URL" HTTP_PROXY="$WARP_PROXY_URL" timeout 45 python3 ~/script/download_asset.py --repo Hana-ame/azure-go --dest azure.bin; then
    chmod +x azure.bin
  else
    echo "azure.bin 下载失败, 用现有二进制启动: $(date)"
  fi
  if [ -x azure.bin ]; then
    nohup ./azure.bin > ./nohup.out 2>&1 &
  fi
  cd ~
fi

sleep 180;

~/script/vps/backup.sh

cd ~/script && git pull;