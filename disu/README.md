# DirtyInit Superuser Broker (DISU)

Experimental userspace su-compatibility broker for DirtyInit.

Current status: Phase 1 protocol/peer-credential staging implementation. It is not an operational root manager and does not execute requests yet.

See [Phase 0/1 checkpoint](../notes/dirtyinit-sud-phase1-20261217.md).

## Build (Termux)

```sh
pkg install clang
mkdir -p "$HOME/disu"
clang -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -O2 \
  -I"$HOME/disu" "$HOME/disu/dirtyinit-sud.c" \
  -o "$HOME/disu/dirtyinit-sud"
```

## Run (staging only)

```sh
mkdir -p /data/local/tmp/disu
"$HOME/disu/dirtyinit-sud" \
  /data/local/tmp/disu/su.sock \
  /data/local/tmp/disu/phase1-audit.log
```

The daemon only validates framed requests, records SO_PEERCRED, and acknowledges. EXEC_REQ is explicitly rejected with EOPNOTSUPP. Do not deploy as a production su provider.

## Protocol

12-byte little-endian header: magic DISU (0x44495355), version 1, message type, payload length. Maximum payload: 65536 bytes.
