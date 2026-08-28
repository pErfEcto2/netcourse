#!/usr/bin/env bash
# Authoring tool, not shipped to the learner and not part of any lab.
# Builds a throwaway VLAN topology in docker, captures the trunk link, and
# writes assets/802.1q-trunk.pcap. Run it from the repository root:
#
#     bash content/m09-vlans/assets/make-pcap.sh
#
# Everything it creates is labelled m09.pcap and removed on exit.
set -uo pipefail

PFX="m9pc"
OUT="$(cd "$(dirname "$0")" && pwd)/802.1q-trunk.pcap"
IMG="netcourse/lab:1"
TMP="$(mktemp -d)"
NODES="h1 h2 h3 tr sw"

S() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo -n "$@"; fi; }
N() { local node="$1"; shift; S ip netns exec "${PFX}-${node}" "$@"; }

cleanup() {
  docker rm -f $(docker ps -aq --filter label=m09.pcap 2>/dev/null) >/dev/null 2>&1
  for node in $NODES; do S rm -f "/var/run/netns/${PFX}-${node}"; done
  rm -rf "$TMP"
}
trap cleanup EXIT

echo "== starting nodes"
for node in $NODES; do
  docker run -d --name "${PFX}-${node}" --hostname "$node" --network none \
    --cap-add NET_ADMIN --cap-add NET_RAW --label m09.pcap=1 \
    --sysctl net.ipv6.conf.all.disable_ipv6=1 \
    "$IMG" sleep infinity >/dev/null || exit 2
done
S mkdir -p /var/run/netns
for node in $NODES; do
  pid=$(docker inspect -f '{{.State.Pid}}' "${PFX}-${node}")
  S ln -sfT "/proc/${pid}/ns/net" "/var/run/netns/${PFX}-${node}"
done

wire() {  # wire <node> <node-if> <sw-if> <index>
  local node="$1" nif="$2" sif="$3" idx="$4"
  S ip link add "${PFX}${idx}a" type veth peer name "${PFX}${idx}b"
  S ip link set "${PFX}${idx}a" netns "${PFX}-${node}"
  S ip link set "${PFX}${idx}b" netns "${PFX}-sw"
  N "$node" ip link set "${PFX}${idx}a" name "$nif"
  N sw      ip link set "${PFX}${idx}b" name "$sif"
  N "$node" ip link set "$nif" up
  N sw      ip link set "$sif" up
}

echo "== wiring"
wire h1 eth0 eth0 1
wire h2 eth0 eth1 2
wire h3 eth0 eth2 3
wire tr eth0 eth3 4

echo "== switch: vlan aware bridge"
N sw ip link add br0 type bridge vlan_filtering 1
N sw ip link set br0 up
for i in eth0 eth1 eth2 eth3; do N sw ip link set "$i" master br0; done
N sw bridge vlan del dev eth0 vid 1
N sw bridge vlan add dev eth0 vid 10 pvid untagged
N sw bridge vlan del dev eth1 vid 1
N sw bridge vlan add dev eth1 vid 20 pvid untagged
# eth2 stays an access port on the native vlan 1, eth3 is the trunk
N sw bridge vlan add dev eth3 vid 10
N sw bridge vlan add dev eth3 vid 20
N sw bridge vlan show

echo "== addresses"
N h1 ip addr add 10.9.10.11/24 dev eth0
N h2 ip addr add 10.9.20.12/24 dev eth0
N h3 ip addr add 10.9.1.14/24 dev eth0
N tr ip addr add 10.9.1.13/24 dev eth0
for pair in "10 10.9.10.13" "20 10.9.20.13"; do
  set -- $pair
  N tr ip link add link eth0 name "eth0.$1" type vlan id "$1"
  N tr ip addr add "$2/24" dev "eth0.$1"
  N tr ip link set "eth0.$1" up
done
N tr ip -br addr

echo "== capturing on the trunk"
S ip netns exec "${PFX}-tr" tcpdump -i eth0 -w "$TMP/cap.pcap" -U -s 200 \
  --immediate-mode -Z root >/dev/null 2>"$TMP/err" &
CAPPID=$!
for _ in $(seq 1 40); do grep -q "listening on" "$TMP/err" && break; sleep 0.25; done

N h1 ping -c3 -i 0.3 -W1 10.9.10.13 >/dev/null 2>&1
N h2 ping -c3 -i 0.3 -W1 10.9.20.13 >/dev/null 2>&1
N h3 ping -c3 -i 0.3 -W1 10.9.1.13  >/dev/null 2>&1

echo "== injecting one double tagged frame onto the trunk"
docker exec -i "${PFX}-tr" python3 - <<'PY'
import socket, struct, fcntl
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
s.bind(("eth0", 0))
mac = fcntl.ioctl(s.fileno(), 0x8927, struct.pack("256s", b"eth0"))[18:24]
dst = bytes.fromhex("aabbcc000001")
# outer tag vlan 10, inner tag vlan 20, then a plain IPv4 icmp echo
tags = struct.pack("!HHHH", 0x8100, 10, 0x8100, 20)
icmp = struct.pack("!BBHHH", 8, 0, 0, 0x4d09, 1) + b"double tagged"
ihl = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(icmp), 0x1234, 0,
                  64, 1, 0, socket.inet_aton("10.9.20.13"),
                  socket.inet_aton("10.9.20.99"))
frame = dst + mac + tags + struct.pack("!H", 0x0800) + ihl + icmp
s.send(frame.ljust(64, b"\x00"))
print("sent", len(frame), "bytes")
PY

sleep 1
kill "$CAPPID" 2>/dev/null
wait "$CAPPID" 2>/dev/null
S chown "$(id -u):$(id -g)" "$TMP/cap.pcap"
cp "$TMP/cap.pcap" "$OUT"
echo "== wrote $OUT ($(stat -c%s "$OUT") bytes)"
echo "== vlan ids seen"
tshark -r "$OUT" -Y vlan -T fields -e frame.number -e vlan.id 2>/dev/null | sort -u -k2
echo "== frame counts"
printf 'total    %s\n' "$(tshark -r "$OUT" 2>/dev/null | wc -l)"
printf 'tagged   %s\n' "$(tshark -r "$OUT" -Y vlan 2>/dev/null | wc -l)"
printf 'vlan 10  %s\n' "$(tshark -r "$OUT" -Y 'vlan.id == 10' 2>/dev/null | wc -l)"
printf 'vlan 20  %s\n' "$(tshark -r "$OUT" -Y 'vlan.id == 20' 2>/dev/null | wc -l)"
printf 'untagged %s\n' "$(tshark -r "$OUT" -Y '!vlan' 2>/dev/null | wc -l)"
