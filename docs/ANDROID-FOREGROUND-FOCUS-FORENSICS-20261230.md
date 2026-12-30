# Android foreground, Home/Recents and KRDNH startup forensics — 2026-12-30

**Target:** Samsung SM-A146U / Android 15 / Termux / Kali PRoot + RustDesk / Broccoli Core co-development automation.

**Scope of this pass:** read-only GitHub source and historical-log inspection while the phone is intentionally held in Shizuku-only pre-initialization state. SamsungRootKit, DirtyInit, `~/init`, and `~/krdnh` have not been run this boot. RDC currently reports the handset OFFLINE (last seen 19 minutes ago); no live phone shell, process list, logcat, activity history, or service state was obtained.

## Executive finding

There are two distinct source-level mechanisms that can produce the symptoms, and they must not be conflated:

1. **Repeated foreground theft to Grok is directly implemented in Broccoli Core.** The heal daemon calls `chat_focus_first.sh reuse` on every 45-second loop without checking whether the user is actively using another app. That script calls Android `am start` for Grok. Historical `chat_focus.log` records repeated `LAUNCH reuse pkg=ai.x.grok` events. This can repeatedly pull the handset away from ChatGPT or Termux. It does not itself issue Android Home or Recents.
2. **A direct Home-button injection exists in a diagnostic script.** `tools/heal_debug_all.py` calls `input keyevent 3` with an explicit `# HOME` comment. If this script is run, it intentionally sends the Android Home key. Static search did not find a literal Recents key event (187), `GLOBAL_ACTION_RECENTS`, or a `performGlobalAction` implementation in the searched Broccoli Core default-branch snapshot. This does not rule out dynamic/indirect calls or a different installed revision.

The inspected KRDNH/RustDesk start scripts do **not** contain Android `am start`, `input keyevent`, Home, or Recents calls. The RustDesk launcher does explicitly launch/raise Firefox inside the Kali Xvnc display. That can change focus inside the remote desktop, but it is not an Android Home/Recents command.

**Root cause classification:** repeated Grok foreground stealing is SOURCE_DOCUMENTED and supported by historical logs; the exact current-boot trigger is NOT_PROVEN. The explicit Home event is SOURCE_DOCUMENTED, but whether the diagnostic script ran during the reported incidents is NOT_PROVEN. The Recents trigger is NOT_PROVEN.

## 1. KRDNH and RustDesk start-path audit

Audited source on `integration/firefox-rustdesk-disu-bootstrap-20261230`:

| File | Blob SHA | Finding |
|---|---|---|
| `scripts/krdnh` | `3333d522dedc7294c14bcc637bbc0545bbd7c09c` | Normal `start` is an idempotent ensure path: wake lock, storage check, relays, mounts, Xvnc, RustDesk server, status. No Android Activity or key-event invocation. |
| `scripts/nethunter-rustdesk-start.sh` | `d21c51b0faf11afaa6c66d2dd1ad3c07f3777b99` | Start path may reconcile VNC/XFCE and then always invokes the Kali Firefox wrapper. |
| `scripts/firefox-kali` | `7d658be27e4f0c8a91b0a0fafb017aed93e7a4c5` | Uses `xdotool windowmap/windowactivate/windowraise/windowfocus` against `DISPLAY=:1`; this is X11 focus inside VNC, not Android navigation. |
| `scripts/nethunter-rustdesk-xstartup.sh` | `711c3e9c3002814589493da888f5176192db251e` | Starts XFCE/xfwm4 or lean WM in the Kali Xvnc session; no Android navigation injection found. |
| `scripts/termux-services/rustdesk-desktop/run` | `016c749dcd561876200ecbbebfcca141d499bdaa` | A TERM/INT/HUP trap calls the RustDesk start script's `stop` action. This can stop the VNC/XFCE/RustDesk stack if the supervisor receives a signal; it does not issue Android Home/Recents. |

### KRDNH caution

The ordinary `~/krdnh` start path is not the same as `~/krdnh --restart`. The restart mode explicitly stops the RustDesk server, Xvnc, and relay daemons. The separate `nethunter-rustdesk-start.sh start_vnc` reconciliation path may kill the existing VNC PRoot process and stop the XFCE process tree when its health predicate fails (port 5901, managed marker, X11 readiness, and exactly one VNC PRoot process). This can explain a remote desktop disappearing or being rebuilt, but not a native Android Home/Recents action.

Do not run either startup path until the Shizuku-only baseline is captured. Do not change the VNC health predicate or supervisor signal handling based only on the Android launcher symptom.

## 2. Broccoli Core foreground automation audit

The source search inspected the GitHub default-branch snapshot at commit `81856caec90b1bc6893fbd8b98ab073d95cd9e07`. This is a source reference, not proof that these exact blobs are installed on the phone at this boot.

| File | Blob SHA | Relevant behavior |
|---|---|---|
| `tools/heal_daemon.sh` | `00522524ee4dd99ef6f5c0e6feb713aefef79142` | Infinite loop; every 45 seconds calls `chat_focus_first.sh reuse` without a user-idle guard. |
| `tools/chat_focus_first.sh` | `2e5178249713c4a30532ef29b8f1426e26a52e87` | Calls `am start` for the Grok package in both `new` and `reuse` modes. This intentionally moves Grok to the foreground. |
| `tools/broccoli_heal_supervisor.sh` | `e8102b82acd1ec7274c2dce077f3005afd5334ab` | Its explicit `start` command launches `heal_daemon.sh` and `poll_loop.sh`. |
| `tools/agent_ensure_running.sh` | `440de8dcfdc90c8fd9f580fdbd787776fe23ab44` | Starts `agent_daemon.sh` and the separate `heal_supervisor.sh`; it does not directly start `broccoli_heal_supervisor.sh`. |
| `tools/start_dev_task.sh` | `3fa760d666b628f87310c01e6cbf42eb655fc906` | Force-stops Chrome, then runs the Codev wire `open`, `in`, and `out` paths. This intentionally foregrounds Grok. |
| `tools/open_codevel.sh` | `caa8e9d0f12bc97c5a4f8e06f790ce14ec577931` | Launches Grok twice and runs the Grok TOS dismissal helper. |
| `tools/codevel_wire.sh` | `5824a5a639e9ee5b0c281a013d919fb2838c0e41` | `open`, `dump`, `in`, and `out` paths call `launch_grok`; the explicit loop is separate. |
| `tools/heal_debug_all.py` | `6d8c5a6cff592478c9537abbc787920e5d29479d` | Diagnostic `input_test()` sends `input keyevent 3` (Home), then `live_automation_probe()` launches Grok and injects UI taps/keys. |

### Historical evidence

The repository's historical `reports/chat_focus.log` records repeated `LAUNCH reuse pkg=ai.x.grok` events on July 7 and July 10, 2026, followed by focus verification failures. Historical `reports/agent_loop.log` also records repeated `foreground_grok` / `foreground_rish_am_start` activity and several launch timeouts. The July 7 `reports/INVENTORY_REPORT.md` records an `agent_daemon` and `heal_supervisor` process in the captured inventory.

These logs support that foreground-launch automation was actually used historically. They do not prove which daemon is running in the December 30 boot. The currently fetched `reports/heal_daemon.log` path is absent from the GitHub snapshot, so its full historical tick cadence cannot be correlated here.

### Distinction: Home versus app focus

- `am start` for Grok: foregrounds Grok. It can steal focus from ChatGPT or Termux.
- `input keyevent 3`: sends Home. This is explicitly present in `heal_debug_all.py`.
- Recents: no direct literal keycode 187 or named Recents global action was found in this snapshot.
- X11 `xdotool windowactivate`: focuses a window inside Kali's VNC display, not a native Android app.

The default `display_lane.py` policy is `user_primary`, but its idle calculation treats an absent/empty touch ring as an old timestamp (zero), which mathematically reports the user idle. In the inspected snapshot, `may_run_foreground_ui()` is exposed through `broccoli_secondary_display.py`; no direct call from `codevel_wire.sh` was found. Treat this as a potential policy weakness, not the proven source of the observed Home/Recents behavior.

## 3. Shizuku-only read-only baseline required before root initialization

When RDC reconnects, collect this before SamsungRootKit, DirtyInit, `~/init`, or `~/krdnh`:

1. Android boot ID, uptime, current foreground activity, focused window, navigation mode, and recent task state.
2. `dumpsys activity exit-info` for Termux, ChatGPT, RustDesk, and Termux:API.
3. Process inventory with PID, PPID, UID, process group, command line, start ticks, RSS/PSS where available, and `oom_score_adj` for Termux, RDC/Node, runsvdir, all runsv services, RustDesk, Firefox, and Broccoli daemons.
4. Termux service state, `sv status`, `down` markers, service run scripts, and bounded logs for `commander`, `rustdesk-desktop`, `rustdesk-hbbs`, `rustdesk-hbbr`, and Broccoli automation.
5. Search live process command lines and logs for `heal_daemon.sh`, `chat_focus_first.sh`, `heal_debug_all.py`, `start_dev_task.sh`, `open_codevel.sh`, `codevel_wire.sh`, `wire_loop_full.sh`, `agent_daemon.sh`, and any input-injection wrapper.
6. Read-only snapshot of the Broccoli Core policy files and logs: `meta/display_policy.json`, `godmode/buffer/touch_ring.jsonl`, `reports/chat_focus.log`, `reports/heal_debug_last.json`, `reports/heal_daemon.log`, `reports/agent_daemon.log`, and `reports/wire.log` (redact user content and secrets).
7. Capture event log timestamps around any reproduced unexpected switch: activity resume/task-to-front events, SystemUI input events if accessible, and process lifecycle. Correlate the event to the daemon/script PID and the command that ran.

Do not invoke `input keyevent`, `am start`, `am force-stop`, `monkey`, any Home/Recents action, or any automation loop during this baseline. Use only read-only queries. Do not print private keys, RustDesk credentials, tokens, or raw personal chat content.

## 4. Remediation gate

No code or device setting was changed in this pass.

After the live evidence identifies the installed caller and the current branch/revision, make the smallest isolated fix with tests:

- Foreground policy must fail closed when touch telemetry is absent, stale, malformed, or unavailable.
- User-primary mode must never launch another app merely because no touch events were recorded.
- Any Grok foregrounding must be an explicit one-shot user request or an explicitly enabled secondary-display policy, not a periodic heal action.
- Remove Home-key injection from routine diagnostics; Home/Recents testing must be a separately named, opt-in test with a visible warning and a preflight confirmation.
- Add a regression test proving normal heal/startup paths contain no Android Home/Recents key injection and do not launch Grok while the user-primary foreground is ChatGPT or Termux.
- Keep the RustDesk/Kali X11 focus path isolated from Android foreground control.
- Preserve existing RustDesk identity, peer DB, Firefox profile, Kali rootfs, DNS/hosts state, KSU/DISU state, and protected Git history.

## Evidence ledger

| Claim | Classification |
|---|---|
| KRDNH source contains no Android Home/Recents or Activity-launch command in its inspected start path | SOURCE_DOCUMENTED |
| RustDesk start path explicitly launches/raises Firefox inside Kali Xvnc | SOURCE_DOCUMENTED |
| Broccoli heal daemon repeatedly calls Grok foreground helper without checking user activity | SOURCE_DOCUMENTED |
| Historical logs contain repeated Grok foreground launches/focus attempts | VERIFIED_BY_EXECUTION (historical July 2026 logs only) |
| Broccoli diagnostic script explicitly sends Android Home keyevent 3 | SOURCE_DOCUMENTED |
| That diagnostic ran during the December incidents | NOT_PROVEN |
| A Broccoli automation process is active on the December 30 boot | NOT_PROVEN |
| Current Home/Recents event is caused by KRDNH, God Mode, ghost touch, or One UI | NOT_PROVEN |
| RDC live command channel and Shizuku-only baseline | UNAVAILABLE (device offline at time of audit) |
| Any runtime/device repair in this pass | NONE |
