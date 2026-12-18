# DISU — DirtyInit Superuser Interface

DISU is a local, permission-aware superuser broker for the DirtyInit environment.

## Current implementation

- Phase 1 protocol framing, peer credential capture, audit logging, and rejection tests are complete.
- The Android companion project is a buildable UI foundation. It currently performs a socket reachability probe only.
- No command execution, policy mutation, CLI hook, or production daemon startup is enabled yet.

## Security model

- Authorization is based on kernel-supplied SO_PEERCRED UID/PID, never caller-supplied identity fields.
- Default policy is deny.
- CLI callers can request a bounded grant or explicitly opt into a clearly warned allow-all policy for the CLI principal only. The Manager must not silently broaden that grant to every Android app.
- The manager package UID must be provisioned and verified before its control operations are accepted.
- Audit records are append-only JSONL and should be root-owned mode 0600.

## Build

The companion Android project is under `companion/`. GitHub Actions builds a debug APK and uploads it as an artifact.

## Not production-ready

The current daemon returns EOPNOTSUPP for every recognized opcode. Do not install it as a root broker. Phase 2 must implement a tested transport and authorization gate before any EXEC operation is enabled.

## CLI client

`disu-ctl.c` is a protocol client for status and policy requests. The current Phase 1 daemon intentionally does not implement CTL_REQ, so requests fail closed until the Phase 2 control handler is installed. The `allow-all-cli` command requires an explicit typed confirmation and is scoped to the authenticated CLI principal only; it never means all app UIDs.
