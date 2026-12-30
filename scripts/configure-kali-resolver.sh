#!/data/data/com.termux/files/usr/bin/bash
# Configure Kali to use the verified local Broccoli DNS listener first, with
# public DNS fallback so Firefox retains connectivity if the listener is absent.
set -Eeuo pipefail

ROOTFS="${BROCCOLI_KALI_ROOTFS:-/data/local/tmp/kali/rootfs}"
RESOLV="$ROOTFS/etc/resolv.conf"
HOSTS="$ROOTFS/etc/hosts"
EXPECTED="${BROCCOLI_HOSTS_SHA:-127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954}"
BACKUP="$ROOTFS/etc/resolv.conf.pre-broccoli-dns"

fail() { printf 'KALI_DNS_CONFIG_FAIL: %s\n' "$*" >&2; exit 1; }

[ -f "$RESOLV" ] && [ ! -L "$RESOLV" ] || fail "resolv.conf missing or symlink"
[ -f "$HOSTS" ] || fail "Kali hosts file missing"
HOSTS_HASH="$(sha256sum "$HOSTS" | awk '{print $1}')"
[ "$HOSTS_HASH" = "$EXPECTED" ] || fail "Kali hosts hash mismatch: $HOSTS_HASH"
grep -Eq '^hosts:.*files' "$ROOTFS/etc/nsswitch.conf" || fail "NSS files lookup is not enabled"
grep -Eq '0100007F:0035 ' /proc/net/udp || fail "Kali DNS UDP listener 127.0.0.1:53 missing"
grep -Eq '0100007F:0035 ' /proc/net/tcp || fail "Kali DNS TCP listener 127.0.0.1:53 missing"

python3 - <<'PY'
import random, socket, struct

def query(name, qtype):
    labels = name.rstrip(".").split(".")
    qname = b"".join(bytes([len(label)]) + label.encode("ascii") for label in labels) + b"\0"
    ident = random.randrange(1, 65536)
    packet = struct.pack("!HHHHHH", ident, 0x0100, 1, 0, 0, 0) + qname + struct.pack("!HH", qtype, 1)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    sock.sendto(packet, ("127.0.0.1", 53))
    data, _ = sock.recvfrom(4096)
    sock.close()
    if len(data) < 12 or struct.unpack("!H", data[:2])[0] != ident:
        raise RuntimeError("invalid DNS response")
    flags, answers = struct.unpack("!HH", data[2:6])
    if flags & 15:
        raise RuntimeError(f"{name} qtype={qtype} RCODE={flags & 15}")
    offset = 12
    while data[offset]:
        offset += data[offset] + 1
    offset += 5
    values = []
    for _ in range(answers):
        if data[offset] & 0xC0 == 0xC0:
            offset += 2
        else:
            while data[offset]:
                offset += data[offset] + 1
            offset += 1
        rtype, _, _, size = struct.unpack("!HHIH", data[offset:offset+10])
        offset += 10
        raw = data[offset:offset+size]
        offset += size
        if rtype == 1 and size == 4:
            values.append(socket.inet_ntop(socket.AF_INET, raw))
        elif rtype == 28 and size == 16:
            values.append(socket.inet_ntop(socket.AF_INET6, raw))
    return values

a = query("adservice.google.com", 1)
aaaa = query("adservice.google.com", 28)
normal = query("example.com", 1)
if "0.0.0.0" not in a:
    raise SystemExit(f"IPv4 block test failed: {a}")
if "::" not in aaaa:
    raise SystemExit(f"IPv6 block test failed: {aaaa}")
if not normal or any(x in ("0.0.0.0", "::") for x in normal):
    raise SystemExit(f"ordinary DNS test failed: {normal}")
print("KALI_DNS_PROBE_PASS A=0.0.0.0 AAAA=:: example.com=resolved")
PY

if ! grep -Fxq 'nameserver 127.0.0.1' "$RESOLV" ||
   ! grep -Fxq 'nameserver 1.1.1.1' "$RESOLV" ||
   ! grep -Fxq 'nameserver 1.0.0.1' "$RESOLV"; then
  [ -e "$BACKUP" ] || cp -p "$RESOLV" "$BACKUP"
  TMP="$RESOLV.tmp.$$"
  trap 'rm -f "$TMP"' EXIT HUP INT TERM
  printf 'nameserver 127.0.0.1\nnameserver 1.1.1.1\nnameserver 1.0.0.1\n' > "$TMP"
  chmod --reference="$RESOLV" "$TMP" 2>/dev/null || chmod 644 "$TMP"
  mv -f "$TMP" "$RESOLV"
  trap - EXIT HUP INT TERM
fi

grep -Fxq 'nameserver 127.0.0.1' "$RESOLV" || fail "local DNS is not primary"
grep -Fxq 'nameserver 1.1.1.1' "$RESOLV" || fail "public fallback 1 missing"
grep -Fxq 'nameserver 1.0.0.1' "$RESOLV" || fail "public fallback 2 missing"
printf 'KALI_DNS_CONFIG=PASS primary=127.0.0.1 fallback=1.1.1.1,1.0.0.1\n'
