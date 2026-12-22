#!/bin/bash
# HE.net IPv6 隧道(sit1)重建脚本 - 健壮版
# 坑1: 重启后 sit1 是 ifconfig 手建的,不持久;且系统网络初始化可能滞后于本脚本执行,
#      导致 ifconfig 报 "No such device"。解决:循环等待设备,不存在则用 ip tunnel 创建。
# 坑2: 绝不要 down sit0!sit0 是 docker 等服务的 IPv4-in-IPv6 映射设备(::172.x/96 等),
#      down 它再设对端会报 SIOCSIFDSTADDR: No buffer space available,
#      还会连带清掉 sit1 上 api-pack 已生成的地址。
# 坑3: sit1 的 /64 地址由 api-pack 启动时重新生成(Manager.AddAddr),这里只负责隧道设备与路由。

# 等待网络就绪(最多 30s)
for i in $(seq 1 30); do
    ip link show eth0 >/dev/null 2>&1 && break
    sleep 1
done

# 设备不存在则创建(指定 local 为 eth0 公网 IP,保证隧道本地端点正确)
if ! ip link show sit1 >/dev/null 2>&1; then
    ip tunnel add sit1 mode sit remote 216.66.80.30 local 45.130.22.56 ttl 64
fi
ip link set sit1 up
ip link set mtu 1280 dev sit1

# 策略路由:生成的 2001:470:1f0a:6b1::/64 流量强制走 sit1(先删后加保证幂等)
ip -6 rule del from 2001:470:1f0a:6b1::/64 lookup 100 2>/dev/null
ip -6 rule add from 2001:470:1f0a:6b1::/64 lookup 100
ip -6 route del default dev sit1 table 100 2>/dev/null
ip -6 route add default dev sit1 table 100