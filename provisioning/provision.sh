#!/usr/bin/env bash
# WITHDRAWN — v1.9 (Oct 22, 2026), do not run. Kept for the record only:
# no provisioning — no factory reset, no Termux provisioning, no
# `dpm set-device-owner`. See provisioning/README.md.
# provision.sh — one-time Device Owner provisioning for the Packet tablet.
#
# Implements spec 12.6 (agent-led, user-approved) and Appendix C.4:
# idempotent where Android allows it, prints exactly what it changed, and
# never contains the maintenance PIN, a work credential, or an agent key.
#
# PRECONDITIONS (the user performs these — this script checks, not does):
#   * Tablet factory-reset, with NO user accounts present (a Device Owner
#     cannot be set over existing accounts). If this script finds accounts
#     it aborts: that is the one-way door working as designed.
#   * Minimum app set installed: Packet (the APK built by CI), OneDrive,
#     Outlook, Teams, Termux + proot + agent, file manager.
#   * Tablet connected over ADB (wireless debugging paired for this step
#     only; debugging is turned off as the final act, spec 12.6).
#
# Usage: provision.sh [path-to-packet.apk]
#   If an APK path is given it is installed (or reinstalled) first.

set -euo pipefail

APP_ID="dev.paperpacket.app"
ADMIN_COMPONENT="${APP_ID}/.admin.PacketDeviceAdminReceiver"
BLOAT_PACKAGES=(
  com.booking
  com.facebook.katana
  com.qidian.int.reader
  cn.wps.moffice_eng
  com.google.android.youtube
  com.android.vending
  com.android.chrome
)

say() { printf '%s\n' "$*"; }
changed() { printf 'CHANGED: %s\n' "$*"; }
note() { printf 'NOTE: %s\n' "$*"; }

command -v adb >/dev/null 2>&1 || { say "ERROR: adb not on PATH."; exit 1; }

state="$(adb get-state 2>/dev/null || true)"
if [ "$state" != "device" ]; then
  say "ERROR: no device in 'device' state (adb get-state -> '${state}')."
  say "Pair wireless debugging first (build phase / Maintenance Mode only)."
  exit 1
fi
say "Device connected."

# --- Account check: Device Owner requires zero accounts (spec 12.6). ------
accounts="$(adb shell dumpsys account 2>/dev/null | grep -c 'Account {' || true)"
if [ "${accounts:-0}" -gt 0 ]; then
  say "ERROR: ${accounts} account(s) present on the device."
  say "set-device-owner will be refused. Factory reset and re-run BEFORE"
  say "signing into anything (spec 12.6 order matters)."
  exit 1
fi
say "Account check: none present. OK."

# --- Optional APK install ---------------------------------------------------
if [ "${1:-}" != "" ]; then
  [ -f "$1" ] || { say "ERROR: APK not found: $1"; exit 1; }
  adb install -r "$1"
  changed "installed APK: $1"
fi

installed="$(adb shell pm list packages "${APP_ID}" 2>/dev/null || true)"
if ! printf '%s' "$installed" | grep -q "package:${APP_ID}"; then
  say "ERROR: ${APP_ID} is not installed. Pass the CI-built APK path."
  exit 1
fi
say "Packet app present: ${APP_ID}"

# --- Battery: exempt Packet from optimisation / Smart Manager killing ------
# (spec 12.2, L10: the transcription queue must survive the night — AT-31.)
adb shell dumpsys deviceidle whitelist "+${APP_ID}" >/dev/null
changed "deviceidle whitelist: +${APP_ID} (battery-optimisation exempt)"

# --- The one-way door: set Device Owner -------------------------------------
say "Setting Device Owner: ${ADMIN_COMPONENT}"
adb shell dpm set-device-owner "${ADMIN_COMPONENT}"
changed "Device Owner set to ${APP_ID}"

# --- Immediate suspend pass for the named bloat / browser / store set -------
# (The standing policy is applied by Packet itself from policy.json once
# the user sets the maintenance PIN; this pass covers the interval.)
for pkg in "${BLOAT_PACKAGES[@]}"; do
  if adb shell pm list packages "${pkg}" 2>/dev/null | grep -q "package:${pkg}"; then
    adb shell pm disable-user --user 0 "${pkg}" >/dev/null || true
    changed "disabled package (pre-policy pass): ${pkg}"
  fi
done

# --- Virtual RAM (spec 12.1): no portable adb key exists across TCL builds.
note "Disable virtual-RAM / RAM expansion MANUALLY in Settings if the TCL"
note "build offers it (spec 12.1, AT-35). It is swap-based: a lag and wear"
note "source, not free RAM. Record the outcome in the project notes."

cat <<'EOF'

NEXT (in Packet, on the tablet — the user does these):
  1. Open Packet -> Settings -> Provisioning. Confirm "Device Owner: YES".
  2. Set the maintenance PIN and the maintenance timeout (default 60 min).
     The PIN is never typed into any script or file in this repo.
  3. Tap "Apply policy" — Packet suspends every non-allowlisted package
     (Outlook and Teams are allowlisted and are NEVER suspended; the apply
     step diffs for their presence on the allowlist, spec 12.6), sets the
     user restrictions and lock-task packages, and sets the always-on VPN
     to Packet's VpnService. Tap the system VPN-consent dialog if shown.
  4. Run provisioning/verify_lockdown.sh and the spec 15 checks AT-13,
     AT-24, AT-25, AT-26. All must pass before daily use.
  5. FINAL ACT (spec 12.6): push any uncommitted provisioning changes,
     exit Maintenance Mode, and turn debugging OFF. Provisioning is not
     complete until Packet's home screen shows "Provisioned — Work Mode".
EOF
say "provision.sh done."
