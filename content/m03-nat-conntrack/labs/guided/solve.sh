#!/usr/bin/env bash
# CI only. The reference masquerade.
source "${NC_LIB:?}"

cat >"$LAB_DIR/nat.nft" <<'EOS'
table ip nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth1" counter masquerade
	}
}
EOS

n r1 nft -c -f "$LAB_DIR/nat.nft"
n r1 nft -f "$LAB_DIR/nat.nft"
