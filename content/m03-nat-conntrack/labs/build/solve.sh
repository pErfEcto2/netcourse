#!/usr/bin/env bash
# CI only. Publication plus hairpin.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
PUB="${NC_VAR_pub:?}"

cat >"$LAB_DIR/publish.nft" <<EOS
table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		ip daddr 198.51.100.1 tcp dport ${PUB} counter dnat to 10.${OCT}.1.20:${WEB}
	}

	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth0" ip saddr 10.${OCT}.1.0/24 ip daddr 10.${OCT}.1.20 tcp dport ${WEB} counter snat to 10.${OCT}.1.1
	}
}
EOS

n r1 nft -c -f "$LAB_DIR/publish.nft"
n r1 nft -f "$LAB_DIR/publish.nft"
