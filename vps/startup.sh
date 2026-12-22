#!/bin/bash
journalctl --vacuum-time=2d

# 全脚本日志: 半夜自启动失败的原因,以后有日志可查,不用再猜
exec >> /root/startup.log 2>&1
echo "=== startup.sh start: $(date) ==="

~/stalker.sh

# v2ray
systemctl start v2ray
iptables -I FORWARD -p tcp --dport 25 -j DROP

# shijima
nohup ./shijima >> nohup.out 2>&1  &

# azure
cd ./azure/
nohup ./azure.bin > nohup.out 2>&1 &

sleep 10;
# POSIX dot: cron 以 sh 执行脚本, dash 没有 source
. ~/script/vps/net6.sh

cd ~
# w/exhentai: clone 失败/超时则保留现有 ~/exhentai, 不覆盖
rm -rf temp-repo
if timeout 30 git clone --depth 1 --branch master https://github.com/Hana-ame/api-pack.git temp-repo; then
  rm -rf ~/exhentai
  mkdir -p ~/exhentai
  cp -r temp-repo/exhentai/. ~/exhentai/
else
  echo "exhentai 拉取失败(GitHub 超时),保留现有 ~/exhentai: $(date)"
fi
rm -rf temp-repo
# api-pack: 下载失败/超时不能阻塞启动,回退到现有二进制;下载到 .tmp 再原子换入,避免半截文件
# (坑: 之前 download_asset.py 一次瞬时失败导致 && 断链,整个 api-pack 没起来,且 cron 无日志)
if timeout 180 python3 ~/script/download_asset.py --repo Hana-ame/api-pack --dest api-pack-new.tmp; then
  mv -f api-pack-new.tmp api-pack-new && chmod +x api-pack-new
else
  rm -f api-pack-new.tmp
  echo "api-pack-new 下载失败/跳过,使用现有二进制: $(date)"
fi
# api-pack 由 systemd 托管 (CPUQuota=50%), 见 /etc/systemd/system/api-pack.service; 失败回退 nohup
if ! systemctl restart api-pack; then
  nohup ./api-pack-new >> ./nohup.out 2>&1 &
fi

# twitter-pic: vps 不提供 twitter 能力(由 bwh 承担), 保持注释
#cd ~/twitter
#python3 ~/script/download_asset.py --repo Hana-ame/twitter-pic-go --pattern twitter-linux-amd64 --dest twitter.bin && chmod +x twitter.bin;
#nohup ./twitter.bin --addr=127.25.9.21:8080 > nohup.out 2>&1  &
#nohup py caller.py > nohup.out 2>&1  &
#nohup py deamon.py > nohup.out 2>&1 &

# azure
cd ~
if [ -f azure/refresh_token ]; then
  cd azure
  if timeout 180 python3 ~/script/download_asset.py --repo Hana-ame/azure-go --dest azure.bin.tmp; then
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

sleep 180;

~/script/vps/backup.sh

cd ~/script && git pull;
