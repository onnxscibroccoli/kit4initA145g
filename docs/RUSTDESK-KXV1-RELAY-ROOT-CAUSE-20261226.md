# RustDesk KX-v1 relay incompatibility — 2026-12-26

**Status:** root cause SOURCE_DOCUMENTED + VERIFIED_BY_EXECUTION; patched server build PROPOSED/IN_PROGRESS; first frame NOT_PROVEN.

## Confirmed device state

- Android client package: `com.carriez.flutter_hbb`, version 1.5.0.
- The client’s configured rendezvous and relay endpoints are `127.0.0.1:21116` and `127.0.0.1:21117`.
- The Android client key and Kali RustDesk host config key match the current hbbs public key. The hbbr process also receives that same public key via `-k`.
- The client’s saved remote ID matches the host’s `rustdesk --get-id` output.
- Loopback TCP probes to 21116 and 21117 both succeed.
- The deployed hbbs/hbbr are exactly the official RustDesk Server 1.1.16 ARM64 release binaries:
  - hbbs SHA-256: `d578cfea73b9c2da0638bc688d1b3cbee92b53098cf3f4dfdf3c8f29488bf8b0`
  - hbbr SHA-256: `41d9096c3b994890f9dc84a7f441c07e56b116ed57ebf82e65eebd890d29412e`
  - Official archive SHA-256: `6a4ae3c5ca257a4278ded72fd17eb2ca4eeb0356a5425e63a3e7fcb0ec6c155c`
- During an Android connection attempt, the RustDesk 1.5.5 host log records `create_relay requested` to `127.0.0.1:21117`, then `Failed to create relay connection ... Failed to receive public key`. hbbr records the matching `New relay request`. The app remains at Connecting.

## Protocol incompatibility evidence

The failure is not explained by the X11 capture path, missing GTK icon packages, wrong host ID, wrong rendezvous/relay endpoints, or a public-key mismatch:

1. RustDesk Server 1.1.16 and current upstream master commit `691a45e851f68fd7144d5936990a7f7eab9278b4` pin `libs/hbb_common` to `69cea8dafee147848ae88702029f4bf7df7224c3`.
2. The deployed `69cea8d` `src/tcp.rs` has no `KX_VERSION_LATEST` implementation.
3. `hbb_common` commit `4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae` defines `KX_VERSION_LATEST = 1`, `KxTranscript`, and the negotiated/split-key transport methods.
4. RustDesk 1.5.5 uses KX-v1. The newer client/host therefore expects a handshake that the released hbbr/hbbs dependency does not implement. The observed EOF while awaiting the peer public-key message is consistent with the older relay closing the incompatible handshake.
5. Upstream RustDesk Server issue #770 independently proposes this exact dependency bump and identifies the one source API move required: `hbb_common::message_proto::IdPk` to `hbb_common::rendezvous_proto::IdPk`. The issue is open and not merged; this repository is building a pinned, isolated compatibility artifact rather than claiming upstream acceptance.

## Source-pinned remediation

- RustDesk server source: `691a45e851f68fd7144d5936990a7f7eab9278b4` (upstream 1.1.17 source).
- hbb_common submodule: `4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae`.
- Local patch: `patches/rustdesk-server-kxv1-hbb-common.patch` (single `IdPk` namespace move).
- Build workflow: `.github/workflows/rustdesk-server-kxv1-arm64.yml`.
- Target: `aarch64-unknown-linux-musl`, matching the deployed official ARM64 binaries’ static/no-interpreter/no-`DT_NEEDED` format. Do not substitute a Linux glibc build or an Android dynamic-link build without separate compatibility validation.
- Build outputs: hbbs + hbbr only. Preserve the existing `id_ed25519` private/public key pair, ID database, server directory and service run scripts.

## Static ARM64 build adaptation

The first AArch64 musl build reached the OpenSSL dependency and failed because the target OpenSSL development library was unavailable. The server/hbb_common dependency graph includes native-TLS/OpenSSL. Replacing that dependency with Rustls would alter runtime TLS behavior, so the build keeps the existing native-TLS behavior and enables the OpenSSL crate's vendored feature in the pinned hbb_common checkout. The build sets OPENSSL_STATIC=1, checks the resolved Cargo feature tree, and includes the exact vendored-OpenSSL patch in the artifact and SHA-256 manifest. This is a build/linkage patch, not a protocol or runtime configuration change.

- Patch: patches/rustdesk-server-kxv1-vendored-openssl.patch.
- Artifact verifier: scripts/verify-rustdesk-server-kxv1-artifact.sh.
- The artifact remains aarch64-unknown-linux-musl, static, with no ELF interpreter and no DT_NEEDED entries. This matches the currently installed official ARM64 binaries.
- The first build attempt that lacked the vendored patch failed; no server binary was changed on the phone.

The first compile after the vendored-OpenSSL fix exposed a stale lockfile entry for ed25519 1.5.0. The current RustDesk client lockfile uses ed25519 1.5.3 with signature 1.6.4, which is the compatible pair. The server build now updates only ed25519 to 1.5.3, asserts both resolved crate versions, validates cargo metadata with --locked, and then builds/tests with --locked. This avoids a broad dependency refresh.


## Installer and supervisor guard hardening

- Live /proc/<pid>/maps is read through su -M because the RustDesk server runs as KSU root; the same-hash idempotency path now requires the mapped library to be verified.
- The old PID is optional if RustDesk was not running before installation; a new PID must still be present, and if an old PID existed it must change.
- The supervisor stop path checks all non-zombie RustDesk processes (server, main GUI, and tray) plus the IPC socket, rather than checking only the server process.
- Candidate and stock swaps are guarded. If a swap fails, the existing library is retained and a supervisor restart is attempted; failures are reported explicitly.
- Automatic and manual rollback verify the exact stock SHA-256 and the full server/IPC/GUI/display/AppIndicator health markers.
- Termux home and Kali rootfs paths must be absolute and free of shell metacharacters/whitespace before they are interpolated into the root bridge.
- Shell syntax, the expanded static acceptance suite, and actionlint checks pass locally on the device. The static GitHub workflow also passed at commit 8965ae67776eacdc3aff51fb5761d6c8b05bb7ff.


## X11 capture work already applied

- The RustDesk 1.5.5 XCB GetImage fallback artifact is installed in Kali:
  - library SHA-256: `7a42bad48ebea0e89f8a25c644a8b4ecfe0483b222e9c4af6b4d3c1477b9f3a2`
  - target-rootfs `ldd`: PASS; all dependencies resolved.
  - four required XCB GetImage symbols: present.
  - live RustDesk server PID maps the installed non-deleted library: VERIFIED.
- XFCE/X11/VNC health is reported READY. The main RustDesk GUI process was previously hidden by the supervisor treating the `--tray` child as the GUI; the supervisor filter now excludes `--tray`, and the main GUI was started successfully. Root-window `xwd` capture succeeded (3.69 MB).
- The patched capture path cannot be accepted until the relay handshake works and the Android client receives an actual frame.

## Deployment gates

1. Complete and inspect the source-pinned KX-v1 ARM64 build artifact.
2. Verify both binaries are AArch64, static, versioned, and match artifact SHA-256.
3. Back up current hbbs/hbbr binaries and verify hashes. Do not touch the key pair, ID database, RustDesk host library, XFCE, VNC, or other services.
4. Atomically replace only hbbs/hbbr; restart only the hbbs/hbbr services.
5. Confirm host log no longer reports `Failed to receive public key`, the Android app leaves Connecting, and the Kali desktop produces a first frame.
6. Verify mouse/keyboard input, reconnect, and reboot persistence.

No hbbs/hbbr binary has been replaced yet. The client is not connected, and the first frame remains NOT_PROVEN.
