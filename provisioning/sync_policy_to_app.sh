#!/usr/bin/env bash
# sync_policy_to_app.sh — copy the source-of-truth policy into the app.
#
# provisioning/policy.json is the source of truth (spec 6.1, Appendix C.4).
# The Packet app bundles a copy as an Android asset and diffs its running
# policy against it. Run this after editing policy.json so the bundled
# copy cannot drift silently; CI may do the same before building the APK.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="${here}/policy.json"
dest_dir="${here}/../app/android/app/src/main/assets"
dest="${dest_dir}/policy.json"

mkdir -p "${dest_dir}"
cp "${src}" "${dest}"
echo "policy.json -> app/android/app/src/main/assets/policy.json"
echo "NOTE: commit both files together; the repo is the diff surface."
