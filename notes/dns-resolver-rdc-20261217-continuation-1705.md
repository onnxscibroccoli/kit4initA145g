

## RDC resume checkpoint — 2026-12-17 17:05 local

RDC reports the Galaxy A14 localhost device online (device ID `566d623e-df45-4b16-b2be-4cbd08567a49`, app v0.3.6). A fresh read-only status probe was submitted, but the RDC start-process call remained pending and returned no device output. A second harmless shell liveness probe also remained pending. Neither has been treated as completed; do not submit duplicate calls while their call IDs remain pending. This means the device state has **not** been freshly revalidated in this checkpoint.

The last committed device evidence remains the 16:40 Binder inventory: `android.system.net.netd.INetd/default`, `netd`, `netd_listener`, and `network_management` appeared in `service list`; legacy `service check`/ `dumpsys netd` did not resolve the service; no supported read-only Binder inspection route was identified. No firewall baseline was captured.

### Engineering gate

Do not install dnsmasq as a production service, add interception rules, change Private DNS, alter IPv6, or replace hosts until RDC returns an observable command result and the active firewall state can be snapshotted. The isolated dnsmasq resolver test is proven; system-wide interception and persistence are not.

The implementation must retain:
- dedicated, idempotent IPv4 chains and exact-rule state tracking;
- preflight and complete IPv4/IPv6 baseline capture;
- UDP and TCP port 53 handling without redirect loops;
- apply/verify/rollback with automatic rollback after partial failure;
- no flushes or edits to unrelated Android firewall rules;
- IPv6 handled as a separately tested design, not by copying IPv4 NAT rules;
- explicit preservation of Mullvad Private DNS and the unapproved hosts candidate.

### Immediate resume action

Recover the pending RDC call results first. If RDC remains stalled, restore the RDC session/device connection and verify a single harmless command before running isolated DirtyInit read-only checks. Never retry a still-pending call or interpret a pending response as device success. No device configuration or firewall state was changed by this checkpoint.
