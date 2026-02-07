cd ~;
export MYSQL_PWD='__REDACTED__'
mariadb-dump -h localhost -P 3306 -u kaban -p__REDACTED__ shijima > shijima.sql
tar -zcvf shijima.sql.$(date +%F).tar.gz shijima.sql
rclone copy shijima.sql r2:bak/shijima/
rclone copy shijima.sql.$(date +%F).tar.gz r2:bak/shijima/
rm  shijima.sql  shijima.sql.$(date +%F).tar.gz
rclone copy twitter/twitter.db r2:bak/twitter/
rclone copy twitter/twitter.db-wal r2:bak/twitter/
rclone copy twitter/twitter.db-shm r2:bak/twitter/
rclone copy twitter/twitter.db r2:bak/twitter/$(date +%F)/
rclone copy twitter/twitter.db-wal r2:bak/twitter/$(date +%F)/
rclone copy twitter/twitter.db-shm r2:bak/twitter/$(date +%F)/

cd ~/azure/;
tar -czf azure_tokens.tar.gz access_token refresh_token .env
rclone copy azure_tokens.tar.gz r2:bak/azure/