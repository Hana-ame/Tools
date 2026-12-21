#!/bin/bash

# 1. 创建调试日志，把标准输出和错误输出都塞进去
exec >> /root/reboot_debug.log 2>&1
echo "=========================================="
echo "脚本触发时间: $(date)"
echo "=========================================="

# 开启追踪模式（会打印出具体执行到了哪一行）
set -x

# 2. 强制加载系统环境变量
source /etc/profile
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH

BASE_DIR="/root"

# 3. 上传后端：Cloudflare R2 桶 bak（S3 API，经 rclone）
#    2026-11-19 起日志不再上传到 upload.moonchan.xyz 图床。
#    依赖：/root/upload.py 支持 --r2 / --r2-prefix（源 ~/.claude/skills/uploader/scripts/upload.py，部署副本 skrime/upload.py）
#    依赖：/root/.config/rclone/rclone.conf 里有 [r2] remote（与 backup.sh 同一份）；公网读域 https://bak.moonchan.xyz/
#    key 形态：bak/<prefix>/<UTC 日期>/<文件名>.gz
R2_PREFIX_ROOT="vps-log"

# 任务一：组合命令 -> 临时文件 -> gzip -> 上传 R2 bak（vps-log/nohup 前缀）
FILTERED_LOG=/tmp/vps-nohup-filtered.log
(
  cat ${BASE_DIR}/nohup.out | grep coo | grep -v 127.0.0.1
  printf '\n\n\n'
  cat ${BASE_DIR}/nohup.out | grep bid=23 | grep -v 127.0.0.1
  printf '\n\n\n'
  cat ${BASE_DIR}/nohup.out | grep bid=101 | grep -v 127.0.0.1
  printf '\n\n\n'
  cat ${BASE_DIR}/nohup.out | grep 99999
) > ${FILTERED_LOG}
/usr/bin/py ${BASE_DIR}/upload.py ${FILTERED_LOG} --gzip --r2-prefix=${R2_PREFIX_ROOT}/nohup
rm -f ${FILTERED_LOG}

# 任务二：twitter 日志 -> gzip -> 上传 R2 bak（vps-log/twitter 前缀）
/usr/bin/py ${BASE_DIR}/upload.py ${BASE_DIR}/twitter/nohup.out --gzip --r2-prefix=${R2_PREFIX_ROOT}/twitter

echo "=== Python 任务执行结束 ==="

# 4. 【关键】调试期间务必先注释掉重启命令！
# 否则你刚报完错服务器就断开了，根本没机会看日志
sleep 10;
/sbin/reboot;

exit 0;