#!/usr/bin/env python3
"""Build the quiz pcaps for m04. Offline, deterministic, no capture needed.

Run from anywhere:  python3 make_pcaps.py
Writes zero-window.pcap and middlebox-rst.pcap next to this script.
"""
import struct
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAC_A = bytes.fromhex("020000000a01")
MAC_B = bytes.fromhex("020000000b01")


def ip_sum(data: bytes) -> int:
    if len(data) % 2:
        data += b"\x00"
    total = 0
    for i in range(0, len(data), 2):
        total += (data[i] << 8) + data[i + 1]
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def tcp(src, dst, sport, dport, seq, ack, flags, win, payload=b"", opts=b"", ttl=64,
        ip_id=0, df=True):
    """Build one ethernet frame carrying IPv4 + TCP."""
    if len(opts) % 4:
        opts += b"\x00" * (4 - len(opts) % 4)
    offset = (5 + len(opts) // 4) << 4
    head = struct.pack("!HHIIBBHHH", sport, dport, seq, ack, offset, flags, win, 0, 0)
    seg = head + opts + payload
    s_raw, d_raw = bytes(map(int, src.split("."))), bytes(map(int, dst.split(".")))
    pseudo = s_raw + d_raw + struct.pack("!BBH", 0, 6, len(seg))
    csum = ip_sum(pseudo + seg)
    seg = seg[:16] + struct.pack("!H", csum) + seg[18:]
    total = 20 + len(seg)
    frag = 0x4000 if df else 0
    ip = struct.pack("!BBHHHBBH", 0x45, 0, total, ip_id, frag, ttl, 6, 0) + s_raw + d_raw
    ip = ip[:10] + struct.pack("!H", ip_sum(ip)) + ip[12:]
    eth = (MAC_B + MAC_A if src.endswith(".10") else MAC_A + MAC_B) + b"\x08\x00"
    return eth + ip + seg


def write(name, frames):
    out = HERE / name
    with out.open("wb") as fh:
        fh.write(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1))
        for when, frame in frames:
            fh.write(struct.pack("<IIII", 1756300000 + int(when),
                                 int(round((when % 1) * 1e6)), len(frame), len(frame)))
            fh.write(frame)
    print(f"{out.name}: {len(frames)} frames, {out.stat().st_size} bytes")


SYN, SYNACK, ACK, PSH_ACK, RST_ACK, FIN_ACK = 0x02, 0x12, 0x10, 0x18, 0x14, 0x11
MSS1460 = bytes.fromhex("020405b4") + bytes.fromhex("0402") + b"\x01\x03\x03\x07"

# ---------------------------------------------------------------- zero window
# 10.20.1.10 uploads to 10.20.2.10:9000. The receiving application accepts the
# connection and never reads, so its window walks down to zero and stays there.
C, S, CP, SP = "10.20.1.10", "10.20.2.10", 51044, 9000
f, t, cseq, sseq = [], 0.0, 1000, 7000
f.append((t, tcp(C, S, CP, SP, cseq, 0, SYN, 64240, opts=MSS1460, ip_id=1)))
t += 0.0004
f.append((t, tcp(S, C, SP, CP, sseq, cseq + 1, SYNACK, 4096, opts=MSS1460, ttl=63, ip_id=1)))
t += 0.0001
cseq += 1
sseq += 1
f.append((t, tcp(C, S, CP, SP, cseq, sseq, ACK, 64240, ip_id=2)))
# the receiver never reads, so its advertised window walks down to zero
for step, (size, win) in enumerate(((1448, 2648), (1448, 1200), (1200, 0))):
    t += 0.0002
    f.append((t, tcp(C, S, CP, SP, cseq, sseq, PSH_ACK, 64240,
                     payload=b"X" * size, ip_id=3 + step)))
    cseq += size
    t += 0.0003
    f.append((t, tcp(S, C, SP, CP, sseq, cseq, ACK, win, ttl=63, ip_id=2 + step)))
# the sender is now blocked and can only probe
for step, gap in enumerate((0.2, 0.4, 0.8, 1.6)):
    t += gap
    f.append((t, tcp(C, S, CP, SP, cseq, sseq, ACK, 64240, payload=b"X", ip_id=20 + step)))
    t += 0.0003
    f.append((t, tcp(S, C, SP, CP, sseq, cseq, ACK, 0, ttl=63, ip_id=20 + step)))
write("zero-window.pcap", f)

# -------------------------------------------------------------- middlebox RST
# Captured at the client. The handshake completes, the request goes out, and a
# reset comes back wearing the server's address but arriving one hop too soon.
C, S, CP, SP = "10.20.1.10", "10.20.2.10", 44120, 8080
f, t, cseq, sseq = [], 0.0, 300000, 900000
f.append((t, tcp(C, S, CP, SP, cseq, 0, SYN, 64240, opts=MSS1460, ip_id=1)))
t += 0.0006
f.append((t, tcp(S, C, SP, CP, sseq, cseq + 1, SYNACK, 65160, opts=MSS1460, ttl=63, ip_id=1)))
t += 0.0001
cseq += 1
sseq += 1
f.append((t, tcp(C, S, CP, SP, cseq, sseq, ACK, 64240, ip_id=2)))
t += 0.0002
get = b"GET /report.bin HTTP/1.1\r\nHost: 10.20.2.10:8080\r\nUser-Agent: curl/8.9.1\r\nAccept: */*\r\n\r\n"
f.append((t, tcp(C, S, CP, SP, cseq, sseq, PSH_ACK, 64240, payload=get, ip_id=3)))
cseq += len(get)
t += 0.0003
f.append((t, tcp(S, C, SP, CP, sseq, cseq, RST_ACK, 0, ttl=64, ip_id=0)))
write("middlebox-rst.pcap", f)
