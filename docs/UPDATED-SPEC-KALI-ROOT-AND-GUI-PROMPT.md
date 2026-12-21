# Kali Root + GUI Prompt Specification — Unified RC1 Reference

This document is retained to preserve the source GUI-prompt specification. For current behavior, architectural decisions, test status and the copy-paste SM-A146U runbook, use:

    docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md

Current corrections to the original source specification:
- Allow Always is permanent across broker restarts and device reboots until revoked. It is stored as expires_at=0 in the same root-owned atomic policy.json as timed grants. The former boot-scoped sidecar is not authoritative.
- Allow Always from the broker-launched SuPromptActivity requires a second explicit confirmation using I_ACCEPT_PERSISTENT_ROOT_RISK.
- The broker Intent carries only the opaque request ID. The Activity fetches verified UID/GID/PID/command from the broker and uses PackageManager to map the verified peer UID to package names.
- scripts/kit-nethunter is the only NetHunter interface. Use --mode root for DISU-authorized chroot and --mode proot for PRoot's emulated guest UID 0. PRoot is not real root.
- ~/init reconciles hash-verified staged broker JAR/JNI/control artifacts after DNS checks and does not restart a healthy broker. The DirtyInit relay must first be manually initialized by the operator.
- Android 15 / One UI background Activity presentation is NOT_PROVEN until the device test is completed. am start success is not proof the user saw the prompt; timeout and unavailable Manager remain default-deny.
- The build, on-device test status and complete acceptance commands are tracked in the canonical implementation document.
