# Android 15 / One UI DISU prompt acceptance

## Current device state — 2026-12-21 post-reboot

- Target: Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35, arm64-v8a.
- The manually initialized DirtyInit relay is live as UID 0 in init context.
- The authoritative Java/Dalvik app_process broker is healthy at PID 24447. disu-ctl status reports admin UID 10347, Manager UID 10416, allow_all_cli=false, two grants, transport app_process.
- The installed Manager UID 10416 is registered with the broker.
- SYSTEM_ALERT_WINDOW AppOp was observed as allow after reboot. This proves the OS permission setting, not that the app monitor is running or that an overlay was rendered.
- No DISU Manager process or SuPromptMonitorService was running during the latest inspection. The user must launch the Manager and explicitly enable its monitor.
- ~/init completed after reboot and a second invocation completed idempotently. The broker, overlays, approved hosts bind and Broccoli DNS remained healthy.
- Kali PRoot runtime passed: guest UID 0 is emulated (CapEff=0, NoNewPrivs=1); inside Kali, su -c id returned actual Android host UID/GID 0 with CapEff 000001ffffffffff. Android filesystem paths were visible. Kali A/AAAA tests passed for blocked adservice.google.com and normal example.com.
- Direct root-mode chroot preflight returns error 77 because Samsung DEFEX SafePlace kills the child process. No mounts were created. Do not disable DEFEX or weaken SELinux/kernel protections to force chroot.
- The DNS regression suite has already passed in the current engineering pass; DNS policy was not changed for broker recovery.

## Required user action

1. Open DISU Manager from the Android launcher so MainActivity is genuinely foregrounded.
2. Tap Enable real-time background approvals.
3. Confirm Android's Display over other apps setting is enabled for DISU Manager (the AppOp currently reads allow; verify in Settings if the app still requests it).
4. Return to DISU Manager and verify the ongoing DISU approval monitor active notification. Allow notifications if Android prompts.
5. Leave Manager and bring another application to the foreground.

## Decision acceptance

Use a caller UID with no active grant. Do not revoke the existing Termux UID grant casually; use a dedicated ungranted test identity or a controlled maintenance plan. Run su -c id. The overlay must show broker-authenticated UID/GID/PID, PackageManager package mapping, timestamp and exact broker command summary.

- Deny: request returns EACCES; command does not execute.
- Allow Once: one request executes; no persistent grant appears in disu-ctl list.
- Allow Always: require the second explicit confirmation; policy.json contains expires_at=0; grant survives a controlled broker restart and is revocable from Manager or disu-ctl deny --uid UID.

The service is user-started as a specialUse foreground service and renders TYPE_APPLICATION_OVERLAY. The broker does not force-start a background Activity. Missing monitor/permission, service failure, RPC failure or timeout remains default-deny.

Do not mark Android 15 / One UI prompt visibility as VERIFIED_ON_DEVICE until the overlay is visibly observed over another app and all three decisions have been exercised. Do not mark persistent grant restart behavior verified until a controlled actual broker restart has been performed.
