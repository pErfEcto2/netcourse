#!/usr/bin/env bash
# CI only. The reference three-zone ruleset.
source "${NC_LIB:?}"
WEB="${NC_VAR_web:?}"

cat >"$LAB_DIR/zones.nft" <<EOS
flush ruleset

table inet zones {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid drop
		ct state established,related counter accept
		iifname "eth0" oifname "eth1" tcp dport ${WEB} ct state new counter accept
		iifname "eth0" oifname "eth2" ct state new counter accept
		iifname "eth1" oifname "eth2" ct state new counter accept
	}

	chain input {
		type filter hook input priority filter; policy drop;
		iif "lo" accept
		ct state established,related accept
	}
}
EOS

n fw nft -c -f "$LAB_DIR/zones.nft"
n fw nft -f "$LAB_DIR/zones.nft"
