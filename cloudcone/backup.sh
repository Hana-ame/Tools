#!/bin/bash
# cloudcone 节点备份（参考 vps/backup.sh，由 cloudcone/startup.sh 开机时执行）
# 备份项按存在/可用性自动跳过：
#   - MariaDB shijima（cloudcone 当前无该业务库，dump 失败即跳过，不产生空文件）
#   - twitter.db（cloudcone 不跑 twitter，无目录自动跳过）
#   - azure tokens -> R2 bak/azure/azure_tokens.cloudcone.tar.gz
#     文件名带节点后缀，避免与 vps/skrime 的 azure_tokens.tar.gz 互相覆盖
cd ~

if ! command -v rclone >/dev/null 2>&1; then
  echo "rclone 未安装, 跳过备份: $(date)" >&2
  exit 0
fi

# MariaDB 仅在运行中时执行 dump，避免未启用时生成 0 字节文件覆盖 R2 备份
if command -v mariadb-dump >/dev/null 2>&1 && systemctl is-active --quiet mariadb 2>/dev/null; then
  export MYSQL_PWD="$(cat /root/.mariadb_backup_pwd 2>/dev/null)"
  if [ -n "$MYSQL_PWD" ] && mariadb-dump -h localhost -P 3306 -u kaban shijima > shijima.sql && [ -s shijima.sql ]; then
    tar -zcf "shijima.sql.$(date +%F).tar.gz" shijima.sql
    rclone copy shijima.sql r2:bak/shijima/
    rclone copy "shijima.sql.$(date +%F).tar.gz" r2:bak/shijima/
  fi
  rm -f shijima.sql "shijima.sql.$(date +%F).tar.gz"
fi

# twitter.db（存在时再同步）
if [ -f twitter/twitter.db ]; then
  rclone copy twitter/twitter.db r2:bak/twitter/
  [ -f twitter/twitter.db-wal ] && rclone copy twitter/twitter.db-wal r2:bak/twitter/
  [ -f twitter/twitter.db-shm ] && rclone copy twitter/twitter.db-shm r2:bak/twitter/
  rclone copy twitter/twitter.db "r2:bak/twitter/$(date +%F)/"
  [ -f twitter/twitter.db-wal ] && rclone copy twitter/twitter.db-wal "r2:bak/twitter/$(date +%F)/"
  [ -f twitter/twitter.db-shm ] && rclone copy twitter/twitter.db-shm "r2:bak/twitter/$(date +%F)/"
fi

if [ -d ~/azure ]; then
  cd ~/azure
  tar -czf azure_tokens.tar.gz access_token refresh_token .env 2>/dev/null || true
  if [ -f azure_tokens.tar.gz ]; then
    rclone copyto azure_tokens.tar.gz r2:bak/azure/azure_tokens.cloudcone.tar.gz
  fi
fi
