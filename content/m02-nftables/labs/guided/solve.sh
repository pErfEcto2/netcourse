#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct answer.
source "${NC_LIB:?}"
SVC="${NC_VAR_svc:?}"

cat >"$LAB_DIR/fw.nft" <<EOS
flush ruleset

table inet fw {
	chain input {
		type filter hook input priority filter; policy drop;
		iif "lo" accept
		ct state established,related counter accept
		ct state invalid drop
		tcp dport ${SVC} ct state new counter accept
	}
}
EOS

n fw nft -c -f "$LAB_DIR/fw.nft"
n fw nft -f "$LAB_DIR/fw.nft"
