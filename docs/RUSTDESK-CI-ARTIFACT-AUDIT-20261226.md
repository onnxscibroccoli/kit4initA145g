# RustDesk CI artifact audit — 2026-12-26

## First completed ARM64 build

**Workflow:** #52001396327 — `RustDesk ARM64 build using verified bridge artifact`  
**Source commit:** `c89b41905b7c64d9a6a0040a37e579c8f9f830d8`  
**Result:** `success`  
**Artifact:** `rustdesk-1.5.5-aarch64-no-sysv-shm-fast`  
**Artifact ID:** `17934040271`  
**Artifact ZIP digest:** `sha256:49b9345865af17eaf0a5fd9dd4797a116f4ec4cb5e6e1e51102ef7ff903f46ba`  
**Artifact expiry:** 2027-01-02 20:19 UTC  
**Library SHA-256:** `c1b2dfc5b1523648fc7ea159d10c2384375d208eeebe7bad24839ce7fdfe464d`

The artifact was downloaded and inspected outside the phone:
- ELF64, little-endian, shared object, AArch64.
- Undefined dynamic symbols include `xcb_get_image`, `xcb_get_image_reply`, `xcb_get_image_data`, and `xcb_get_image_data_length`.
- `DT_NEEDED` includes `libxcb.so.1`, `libxcb-shm.so.0`, and `libxcb-randr.so.0`, plus X11/GTK/Pulse/GStreamer/DBus/GLib dependencies.
- Codec shared-library dependencies for VPX/AOM/YUV/Opus are not listed; build manifest reports static codec linkage.

## Why this artifact is NOT deployment-approved

The artifact came from the older `c89b419` workflow revision. Its ZIP contains only `build-manifest.txt`, `dt-needed.txt`, `librustdesk.so`, and `librustdesk.so.sha256`; it does **not** contain the expected `ldd.txt` output. Its manifest also omits the newer `DT_NEEDED` and `SCRAP_WAYLAND_FEATURE` entries. Therefore, although compilation succeeded and the ELF/XCB symbols are present, the required dependency audit is incomplete. Do not install this artifact.

This is an important distinction: a green native build proves compilation, not target-rootfs runtime compatibility. The corrected workflow revision `6e645470c20ab2ec0703b535ac61be78d94b7e82` adds build-runner `ldd` output and records the dependency manifest. Its fast run #52001936055 has started; full run #52001936056 is pending. The installer must still run `ldd` inside the Kali rootfs before any replacement, because Ubuntu runner linkage alone cannot prove the target rootfs has every dependency.

## Current build queue at audit time

- #52001396327 — completed success; artifact audited above, **not deployable**.
- #52001396332 — full build still in progress at last check.
- #52001936055 — corrected fast build in progress; dependency installation step active.
- #52001936056 — corrected full build pending.
- #52001941262 — corrected static validation success.

## Deployment decision

**HOLD.** Do not deploy the c89 artifact. Wait for the corrected 6e64547 artifact, verify its manifest and symbols, then run the existing guarded installer only after the phone RDC endpoint responds and the target-rootfs dependency checks can execute. Preserve the stock library and do not alter XFCE, VNC, server config, or relay configuration to work around this capture-layer defect.
