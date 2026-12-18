# DirtyInit Superuser Broker (DISU)

Experimental userspace su-compatibility broker for DirtyInit.

Current status: Phase 1 passed on-device. Phase 2 is blocked because DEXEC currently uses envp=NULL and does not implement the required bidirectional stdio/SCM_RIGHTS transport. No su hook or privileged command execution is enabled.

See [Phase 0/1 checkpoint](../notes/dirtyinit-sud-phase1-20261217.md) and [on-device test log](../notes/dirtyinit-sud-phase1-testlog-20261217.md).

## Build (Termux)

```sh
pkg install clang
mkdir -p "$HOME/disu"
clang -std=c11 -Wall -Wextra -Werror -O2 \
  "$HOME/disu/dirtyinit-sud.c" -o "$HOME/disu/dirtyinit-sud"
```

## Staging

Run only with a Termux-owned socket path during protocol tests. The daemon validates SO_PEERCRED and frame bounds, logs requests, and responds EOPNOTSUPP to every opcode. It does not execute commands.

The 0666 socket mode is staging protocol behavior, not authorization. Never treat socket access as permission to grant root. Production must enforce an explicit caller policy.
