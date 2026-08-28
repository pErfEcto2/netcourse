#!/usr/bin/env bash
# CI only. Clamp the MSS on the one router the scenario allows you to change.
source "${NC_LIB:?}"

dsh r1 "nft add table inet clamp
        nft add chain inet clamp forward '{ type filter hook forward priority mangle; policy accept; }'
        nft add rule inet clamp forward tcp flags syn tcp option maxseg size set rt mtu" >/dev/null 2>&1
wait_for "n r1 nft list ruleset 2>/dev/null | grep -q maxseg" 10
exit 0
