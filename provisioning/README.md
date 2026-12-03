# provisioning/ — WITHDRAWN in v1.9 (Oct 22, 2026)

> **WITHDRAWN — kept for the record, do not run.** Provisioning was
> retired in v1.9 (Oct 22, 2026) by the user's decision: no
> provisioning — no factory reset, no Termux provisioning, no
> `dpm set-device-owner`. No coding agent runs on the tablet
> (Route D). The scripts in this folder must not be run now. The app's
> `PolicyManager.applyPolicy` no-ops when Packet is not Device Owner,
> so the policy in `policy.json` is intent only, not enforced policy.
> This folder is retained as the historical record of what
> provisioning would have done (spec sections 5, 12,
> Appendix C.4): the suspend/allowlist policy that was planned,
> Packet's planned exemption from TCL Smart Manager battery killing,
> virtual-RAM off, and the verification steps that would have ended
> with the coding agent suspending itself into Work Mode — a step
> that no longer exists under Route D.

This folder remains the **source of truth for the recorded policy
intent**: the policy the tablet would have been diffed against is
`policy.json` here (spec 6.1). The app bundles a copy as an Android
asset — refresh it with `sync_policy_to_app.sh` after any edit, and
commit both together.

## Files

| File | What it does |
| --- | --- |
| `policy.json` | Machine-readable Appendix A intent: per-app per-mode allow/deny/suspend + notification rules, recorded as intent only (not enforced). Outlook and Teams are **Allow/Allow, never suspended**; Termux is the user's shell only, with no exception for a coding agent; the bloat suspend list names Booking.com, Facebook, Webnovel, WPS Office (spec 12.2); user restrictions per mode; battery exemptions; virtual-RAM off. Contains **no secrets** — the maintenance PIN is set in Packet at provisioning and never enters this repo (Appendix C.4). |
| `provision.sh` | **Withdrawn — do not run.** The one-time, user-approved provisioning run that was planned (spec 12.6): it would have checked adb + zero accounts (aborting if any account existed — Device Owner cannot be set over accounts), optionally installed the CI-built APK, exempted Packet from battery optimisation, run `dpm set-device-owner dev.paperpacket.app/.admin.PacketDeviceAdminReceiver`, done a pre-policy disable pass on named bloat/browsers/Play Store, and printed the on-tablet next steps (set PIN → apply policy → verify → debugging off). |
| `verify_lockdown.sh` | **Withdrawn — do not run.** The adb-side verification that would have run, in the style of AT-13/AT-24/AT-31/AT-35: Device Owner present, each named bloat package suspended/disabled/absent, Outlook/Teams/OneDrive/Termux present and **not** suspended, Packet battery-exempt. Checks adb cannot make (notification classes, overnight queue survival, charge rate, Wi-Fi-state restriction) were printed as MANUAL items mapped to their spec tests — never silently passed. It exited non-zero on any hard failure. AT-13 and AT-24 are retired test IDs. |
| `sync_policy_to_app.sh` | Copies `policy.json` to `app/android/app/src/main/assets/policy.json`. |
| `build-apk.yml` | The GitHub Actions workflow, staged here because the seeding integration could not write into `.github/workflows/`. A workflow **is** placed: the live copy is `.github/workflows/build-apk.yml`. The route is **D** (not Route C) — no coding agent runs on the tablet; all engineering is off-device via this repo + GitHub Actions (see DEVELOPMENT.md). The user personally downloads the APK artifact from GitHub and installs it on the tablet as a standard app. |

## Record of the planned run order (spec 12.6, once) — withdrawn, do not run

The steps below are the record of what the run order was. They were
not carried out under the v1.9 decision and must not be run now.

1. App build complete, CI green, APK downloaded (Appendix C.3 loop).
2. This repo state and the tablet's `TabletPacket/` data were to be backed up.
3. The tablet was to be factory-reset; **no accounts** were to be present.
4. Install the minimum set: Packet, OneDrive, Outlook, Teams,
   file manager.
5. `./provision.sh path/to/packet.apk` — would have run the
   provisioning script (withdrawn; do not run).
6. On the tablet, in Packet: the maintenance PIN was to be set, the timeout
   was to be set (default 60 min), and Apply policy was to be tapped; the
   system VPN-consent dialog was to be tapped if shown. Notification-listener
   access for Packet was to be granted in Android Settings at this point
   too (spec 5.4 defaults).
7. `./verify_lockdown.sh`, then the spec 15 checks AT-13, AT-24,
   AT-25, AT-26 — AT-13, AT-24, and AT-25 are retired test IDs; all
   checks were to pass before daily use.
8. Final act: push uncommitted provisioning changes, turn debugging
   off, exit to Work Mode; Packet's home screen was to show
   "Provisioned — Work Mode".
