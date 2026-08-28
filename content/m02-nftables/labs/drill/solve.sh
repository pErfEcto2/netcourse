#!/usr/bin/env bash
# CI only. Repairs any of the four faults by loading the known-good file, which
# is what you would do in production once you have named the fault.
source "${NC_LIB:?}"
WEB="${NC_VAR_web:?}"

cat >"$LAB_DIR/good.nft" <<EOS
flush ruleset

table inet edge {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid drop
		ct state established,related counter accept
		iifname "eth0" oifname "eth1" tcp dport ${WEB} counter accept
		iifname "eth0" oifname "eth2" counter accept
		iifname "eth1" oifname "eth2" counter accept
	}

	chain input {
		type filter hook input priority filter; policy drop;
		iif "lo" accept
		ct state established,related accept
	}
}
EOS

n fw nft -c -f "$LAB_DIR/good.nft"
n fw nft -f "$LAB_DIR/good.nft"
