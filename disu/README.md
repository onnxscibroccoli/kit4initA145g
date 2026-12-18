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


## Current gate status (2026-12-17)

Phase 2 Gate 2 is blocked by the existing init relay transport: DEXEC can launch commands and propagate exit status, but child stdin/stdout/stderr, PTY, signals, environment, and cwd are not transported. The tested I/O assertion exited 1. The exact source-level cause and device evidence are recorded in [the Phase 2 gate report](../notes/disu-phase2-gate-report-20261217.md). Phases 3–6 are not enabled until a coordinated, versioned init-side relay and client implementation passes Gate 2. The existing debug companion APK CI build is green, but it is not a live broker.
