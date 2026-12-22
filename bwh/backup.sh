#!/bin/bash
# bwh 节点备份：twitter.db（sqlite 在线快照）+ 可选的 azure tokens / MariaDB（参考 vps/backup.sh）
# 线上 twitter.bin 在 bwh 且 DB 有 WAL, 用 sqlite3 在线备份 API 取一致快照,
# 再 rclone 上传到 R2 (bak/twitter/twitter.db + bak/twitter/YYYY-MM-DD/twitter.db,
# 与旧布局命名一致)。
set -u
DB=/root/twitter/twitter.db
SNAP=/tmp/twitter-backup-$$.db
rc=0
if [ ! -f "$DB" ]; then
  echo "[backup] $DB 不存在, 跳过 twitter 备份" >&2
else
  if sqlite3 "$DB" ".backup '$SNAP'" 2>/dev/null; then
    # 完整性校验: 备份文件必须 ok, 否则不上传
    ok=$(sqlite3 "$SNAP" 'PRAGMA integrity_check;' 2>/dev/null | head -1)
    if [ "$ok" != "ok" ]; then
      echo "[backup] integrity_check=$ok, 不上传" >&2
      rc=1
    else
      rclone copyto "$SNAP" r2:bak/twitter/twitter.db
      rclone copyto "$SNAP" "r2:bak/twitter/$(date +%F)/twitter.db"
      rc=$?
      if [ $rc -eq 0 ]; then
        echo "[backup] done $(date -u +%FT%TZ) live_db=$(stat -c%s "$DB") snapshot=ok"
      else
        echo "[backup] FAILED rc=$rc $(date -u +%FT%TZ)" >&2
      fi
    fi
  else
    echo "[backup] sqlite3 .backup 失败" >&2
    rc=1
  fi
  rm -f "$SNAP"
fi

# 以下参考 vps/backup.sh：按存在性可选备份（bwh 当前无 azure/MariaDB 则自动跳过）
if [ -d ~/azure ]; then
  (cd ~/azure && tar -czf azure_tokens.tar.gz access_token refresh_token .env 2>/dev/null || true
   [ -f azure_tokens.tar.gz ] && rclone copyto azure_tokens.tar.gz r2:bak/azure/azure_tokens.bwh.tar.gz)
fi

if command -v mariadb-dump >/dev/null 2>&1 && systemctl is-active --quiet mariadb 2>/dev/null; then
  export MYSQL_PWD="$(cat /root/.mariadb_backup_pwd 2>/dev/null)"
  cd ~
  if [ -n "$MYSQL_PWD" ] && mariadb-dump -h localhost -P 3306 -u kaban shijima > shijima.sql && [ -s shijima.sql ]; then
    tar -zcf "shijima.sql.$(date +%F).tar.gz" shijima.sql
    rclone copy shijima.sql r2:bak/shijima/
    rclone copy "shijima.sql.$(date +%F).tar.gz" r2:bak/shijima/
  fi
  rm -f shijima.sql "shijima.sql.$(date +%F).tar.gz"
fi

exit $rc
