# Agent Prompt Log

## Run 2026-12-19T03:10:00Z

- Starting git HEAD: `2372d25acb3087b61308cde769ee72fa5fa946fd`
- Ending git HEAD after ledger initialization: `4b83e96806515bf1676d480a7d00dfbaf83e63ab`
- Active Gate: Gate 2A (Survival), remains IN_PROGRESS.
- Directive: execute the DISU superuser daemon continuation on `feat/dirtyinit-sud-shim`; preserve existing uncommitted DISU source/UI/runtime assets; do not alter frozen init, OverlayFS, hosts, DNS, overlay-image scripts, or DirtyInit binaries; inspect lowest incomplete gate and advance only on verified evidence.
- Preflight: hosts SHA-256 matched expected `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`. Initial unprivileged `/proc/mounts` view showed EROFS, but authoritative `~/dirtyinit mount` readback confirmed active OverlayFS mounts on `/vendor`, `/system_ext`, and `/product`; `~/init` reported already-healthy mounts and hosts bind. Result: `PREFLIGHT_STATE_OK` after relay-namespace verification. No frozen infrastructure changed.
- Key commands and outcomes:
  - `~/dirtyinit id` -> exit 0; `uid=0(root)`, `context=u:r:init:s0`.
  - `~/dirtyinit-stable-v2 dexec -d toolbox /system/bin/id` -> exit 0; DEXEC system entrypoint works.
  - `CLASSPATH=... dirtyinit-stable-v2 dexec ... app_process ... --help` and shell-wrapped equivalent -> exit 0 but no class/help output; not accepted as proof of DEX class execution or daemon launch.
  - Authoritative relay mount readback -> all three target mounts are OverlayFS, rw.
  - Relay inspection -> PID file reports 4977; `/proc/4977/status` reports UID/GID 0, PPID 1; `/proc/4977/attr/current` reports `u:r:toolbox:s0`.
  - Socket inspection -> `/data/local/tmp/disu/su.sock` exists, root:root, mode 0666.
  - `disu-ctl status` -> exit 0; JSON `ok=true`, transport `app_process`, `allow_all_cli=false`, grants=0.
  - Audit tail contains control/exec events with kernel peer credentials UID 10347, GID 10347, and per-connection PIDs.
- Gate decision: Gate 2A is NOT marked PASSED. The resident broker, UID/context, socket, and peer-credential-bearing requests are observed, but the explicit required PING smoke test has not yet been demonstrated in this run. Continue Gate 2A with an explicit PING/health probe and reconnect-survival check; do not advance to Gate 2B before this evidence exists.
- Regressions: NONE observed. Existing uncommitted `MainActivity.kt`, `disu/README.md`, `disu/disu_proto.h`, `disu/disu_shim.c`, `disu/runtime-matrix-20261218.md`, and `disu/runtime/` were left untouched.
- Next action: inspect the implemented control RPC contract and add/run a protocol-correct PING health probe without modifying frozen infrastructure; then verify broker PID/socket remain live after client disconnect.
