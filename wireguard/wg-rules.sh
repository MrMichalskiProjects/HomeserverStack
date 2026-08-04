#!/bin/sh
# NAT + policy routing for the inbound VPN, run by wg0's PostUp/PostDown
# (mounted at /opt/wg-rules.sh in the container — no exec bit needed, it's
# invoked as "sh /opt/wg-rules.sh up|down"). Peer address decides the exit:
#   10.8.0.2-126                 -> home connection (main table)
#   group 1  10.8.0.128/27 (.129-.158) -> wg1 / table 51
#   group 2  10.8.0.160/27 (.161-.190) -> wg2 / table 52
#   group 3  10.8.0.192/27 (.193-.222) -> wg3 / table 53
#   group 4  10.8.0.224/27 (.225-.254) -> wg4 / table 54
# All four groups are pre-wired: a group whose wgN uplink is missing or down
# hits the blackhole rule — fail closed, never out through the home IP.
set -e
: "${LAN_SUBNET:?LAN_SUBNET not set in the wireguard container environment}"

case "${1:-}" in
  up)   r=add; i=-A ;;
  down) r=del; i=-D ;;
  *) echo "usage: wg-rules.sh up|down" >&2; exit 1 ;;
esac

iptables -t nat $i POSTROUTING -s 10.8.0.0/24 -o eth0 -j MASQUERADE
for n in 1 2 3 4; do
  iptables -t nat $i POSTROUTING -s 10.8.0.0/24 -o "wg$n" -j MASQUERADE
done

# LAN / docker / VPN-peer subnets stay direct for Mullvad groups —
# delete these three if the groups must be Mullvad-only
ip rule "$r" from 10.8.0.128/25 to 10.8.0.0/24 lookup main pref 98
ip rule "$r" from 10.8.0.128/25 to "$LAN_SUBNET" lookup main pref 99
ip rule "$r" from 10.8.0.128/25 to 172.30.0.0/16 lookup main pref 99

# each group: its uplink's table, else the blackhole
tbl=51
for net in 10.8.0.128/27 10.8.0.160/27 10.8.0.192/27 10.8.0.224/27; do
  ip rule "$r" from "$net" lookup "$tbl" pref 100
  ip rule "$r" from "$net" pref 101 blackhole
  tbl=$((tbl + 1))
done
