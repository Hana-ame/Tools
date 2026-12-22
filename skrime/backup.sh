#!/bin/bash
cd ~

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
  [ -f azure_tokens.tar.gz ] && rclone copy azure_tokens.tar.gz r2:bak/azure/
fi
