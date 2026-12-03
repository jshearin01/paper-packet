#!/usr/bin/env bash
# WITHDRAWN — v1.9 (Oct 22, 2026), do not run. Kept for the record only:
# no provisioning — no factory reset, no Termux provisioning, no
# `dpm set-device-owner`. See provisioning/README.md.
# verify_lockdown.sh — adb-side verification of the lockdown (spec 15:
# AT-13 / AT-24 / AT-31 / AT-35, as far as adb can check).
#
# Reports PASS / FAIL / MANUAL per check and exits non-zero if any hard
# check FAILs. Things adb cannot prove (notification classes, overnight
# queue survival, charge rate) are printed as MANUAL checks with the spec
# test that owns them — never silently passed.

set -u

APP_ID="dev.paperpacket.app"
BLOAT_PACKAGES=(
  com.booking
  com.facebook.katana
  com.qidian.int.reader
  cn.wps.moffice_eng
  com.google.android.youtube
  com.android.vending
  com.android.chrome
)
ALLOWED_PACKAGES=(
  com.microsoft.office.outlook
  com.microsoft.teams
  com.microsoft.skydrive
  com.termux
)

failures=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
manual() { printf 'MANUAL: %s\n' "$*"; }

command -v adb >/dev/null 2>&1 || { echo "ERROR: adb not on PATH."; exit 2; }
[ "$(adb get-state 2>/dev/null || true)" = "device" ] || {
  echo "ERROR: no device connected."; exit 2; }

# --- AT-24 (partial): Packet is Device Owner --------------------------------
owners="$(adb shell dpm list-owners 2>/dev/null || true)"
policy_dump="$(adb shell dumpsys device_policy 2>/dev/null || true)"
if printf '%s\n%s' "$owners" "$policy_dump" | grep -q "${APP_ID}"; then
  pass "Packet (${APP_ID}) is reported as Device Owner (AT-24, adb part)"
else
  fail "Packet is NOT Device Owner (AT-24). Run provisioning/provision.sh."
fi

# --- AT-31 (partial): named bloat suspended / unlaunchable -------------------
for pkg in "${BLOAT_PACKAGES[@]}"; do
  if ! adb shell pm list packages "${pkg}" 2>/dev/null | grep -q "package:${pkg}"; then
    pass "bloat absent (not installed): ${pkg}"
    continue
  fi
  state_dump="$(adb shell dumpsys package "${pkg}" 2>/dev/null || true)"
  if printf '%s' "$state_dump" | grep -Eq 'suspended=true|enabled=2|enabled=3|USER_STATE_DISABLED'; then
    pass "bloat suspended/disabled: ${pkg} (AT-31, adb part)"
  else
    fail "bloat still enabled: ${pkg} (AT-31)"
  fi
done

# --- AT-36 (partial): Outlook / Teams present and NOT suspended --------------
for pkg in "${ALLOWED_PACKAGES[@]}"; do
  if ! adb shell pm list packages "${pkg}" 2>/dev/null | grep -q "package:${pkg}"; then
    fail "allowed app missing: ${pkg} (should be installed, never suspended)"
    continue
  fi
  state_dump="$(adb shell dumpsys package "${pkg}" 2>/dev/null || true)"
  if printf '%s' "$state_dump" | grep -q 'suspended=true'; then
    fail "allowed app is SUSPENDED (must never happen): ${pkg}"
  else
    pass "allowed app present and not suspended: ${pkg}"
  fi
done

# --- AT-31 (partial): Packet exempt from battery optimisation ---------------
if adb shell dumpsys deviceidle whitelist 2>/dev/null | grep -q "${APP_ID}"; then
  pass "Packet is on the deviceidle whitelist (battery-optimisation exempt)"
else
  fail "Packet is NOT battery-exempt — Smart Manager may kill the queue (AT-31)"
fi

# --- AT-35 (partial): virtual RAM --------------------------------------------
vram="$(adb shell settings get global ram_expand_size 2>/dev/null || true)"
if [ "${vram}" = "0" ]; then
  pass "virtual-RAM expansion reports 0 (disabled) via settings key"
else
  manual "virtual-RAM state not readable via adb (key='${vram:-unset}')."
  manual "Verify in Settings that RAM expansion is OFF (AT-35), then re-run"
  manual "the AT-30 page-turn measurement to confirm no regression."
fi

# --- Checks adb cannot make ---------------------------------------------------
manual "AT-13: with Wi-Fi on, confirm a browser gets no network while"
manual "Packet/OneDrive sync works in a sync window and Outlook/Teams work"
manual "in Work Mode outside any sync window. (In-app / on-device check.)"
manual "AT-25: Termux cannot launch in Work Mode; Maintenance Mode entry/"
manual "exit and the auto-relock are exercised on-device, with the mode log."
manual "AT-31: queue >= 10 min of transcription, screen off, overnight —"
manual "by morning the queue completed or is still correctly queued."
manual "AT-37: in Work Mode, Outlook mail and Teams chat produce NO"
manual "notification; a Teams meeting reminder / starting alert DOES."
manual "AT-35: time a 30-minute charge from ~20% on the 18 W path and"
manual "record the percentage gained in the project notes."

echo
if [ "${failures}" -gt 0 ]; then
  echo "verify_lockdown: ${failures} hard check(s) FAILED."
  exit 1
fi
echo "verify_lockdown: all adb-checkable checks passed (MANUAL items remain)."
