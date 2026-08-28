#!/usr/bin/env bash
# CI only. Loads the known-good file, which is the production repair once the
# fault has been named.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
PUB="${NC_VAR_pub:?}"

cat >"$LAB_DIR/good.nft" <<EOS
flush ruleset

table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		ip daddr 198.51.100.1 tcp dport ${PUB} counter dnat to 10.${OCT}.1.20:${WEB}
	}

	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth0" ip saddr 10.${OCT}.1.0/24 ip daddr 10.${OCT}.1.20 tcp dport ${WEB} counter snat to 10.${OCT}.1.1
		oifname "eth1" counter masquerade
	}
}

table inet fw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid drop
		ct state established,related counter accept
		ct status dnat counter accept
		iifname "eth0" oifname "eth1" counter accept
	}
}
EOS

n r1 nft -c -f "$LAB_DIR/good.nft"
n r1 nft -f "$LAB_DIR/good.nft"
dsh r1 "conntrack -F" >/dev/null 2>&1
