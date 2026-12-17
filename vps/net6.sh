# 纯 IPv6 VPS：没有 sit1/HE 隧道，轮转地址直接加在 eth0 上，走主路由表出网。
# 这里只做旧 sit0/sit1 及策略路由残留的清理，不再新建隧道。
/sbin/ip link set sit0 down 2>/dev/null
/sbin/ip link set sit1 down 2>/dev/null
/sbin/ip -6 rule del from 2001:470:1f0a:6b1::/64 lookup 100 2>/dev/null
/sbin/ip -6 route flush table 100 2>/dev/null
/sbin/ip link set eth0 up
exit 0
