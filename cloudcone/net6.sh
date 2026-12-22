#!/bin/bash
# cloudcone: uniohost WireGuard IPv6 transit (/56 2a0c:b641:f7c:f100::/56)
# 网卡 uniohost / 地址 / MTU / 路由(默认路由 fwmark 51820 + /56 unreachable) 都由
# wg-quick@uniohost 按 /etc/wireguard/uniohost.conf 配置, 这里只做开机幂等兜底。
# 注意: 本文件被 startup.sh source, 不能有 exit。
if ! ip link show dev uniohost >/dev/null 2>&1; then
  systemctl start wg-quick@uniohost 2>/dev/null || true
fi
