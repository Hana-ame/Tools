export MYSQL_PWD='__REDACTED__'
mariadb-dump -h localhost -P 3306 -u kaban -p__REDACTED__ shijima > shijima.sql
tar -zcvf shijima.sql.$(date +%F).tar.gz shijima.sql
rclone copy shijima.sql.$(date +%F).tar.gz r2:bak/
rm  shijima.sql  shijima.sql.$(date +%F).tar.gz
rclone copy twitter/twitter.db r2:bak/twitter/