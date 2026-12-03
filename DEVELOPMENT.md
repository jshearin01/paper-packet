# DEVELOPMENT.md — build status, honestly

This codebase was authored on a machine with **no Flutter SDK, no Dart,
no Kotlin, no Java, and no Android SDK**. Python 3.12 was available and
the PC companion is fully tested (below). Dart and Kotlin were therefore
first compiled in GitHub Actions (`.github/workflows/build-apk.yml`):
**first green build Oct 22, 2026**, after five rounds of ordinary compile
fixes (Dart syntax/API names, then the Flutter minimum-version ladder —
Gradle wrapper 8.14, AGP 8.11.1, KGP 2.2.20, compileSdk/targetSdk 36,
NDK 28.2.13676358 — all pinned in-repo). Flutter 3.50.1 (stable, Nov
2026) raised its minimum Gradle to 9.3.1 and its minimum AGP to 9.1.1,
so the pins moved to the Flutter 3.50 template pairing: Gradle wrapper
9.5.0, AGP 9.3.1, KGP 2.4.20 (compileSdk/targetSdk 36, NDK
28.2.13676358 unchanged), plus `android.builtInKotlin=false` and
`android.newDsl=false` in `gradle.properties` — the AGP 9 opt-out that
keeps legacy KGP application working, since built-in Kotlin needs every
plugin migrated too. The `packet-apk` artifact is
produced on every push to `main`. Nothing in this file claims a check
passed that did not run; on-device acceptance tests are still pending.

Disk on the authoring machine was fine (99 GB free) — the constraint was
toolchains, not space.

## Validation that DID run (authoring machine)

| Check | Result |
| --- | --- |
| PC test suite (`pc/tests/test_packet_pc.py`, pytest, CPython 3.12 + PyMuPDF) | **24 passed** |
| `bash -n` on `provisioning/*.sh` | OK (3 scripts) |
| `python -m json.tool` on `provisioning/policy.json`, `pc/config.example.json` | valid |
| YAML parse of `app/pubspec.yaml` and `.github/workflows/build-apk.yml` | valid |
| `provisioning/sync_policy_to_app.sh` run; app asset byte-identical to `provisioning/policy.json` | OK |

Re-run the PC tests anywhere with:

```bash
python3 -m venv .venv && . .venv/bin/activate   # or the PC equivalent
pip install pytest pymupdf
pytest pc/tests -q
```

## Status matrix (by spec area)

| Spec area | Status | Notes / what verifies it |
| --- | --- | --- |
| §8 data contracts (manifest, meta, extracts, block IDs, checksums) | **Implemented + tested (PC)**; Dart models mirror them | PC tests pin the byte-level contract; Dart `models/` serialise the same shapes. CI: `flutter analyze` + first real packet round-trip. |
| §9 PC companion (CONFIRM→…→ACT) | **Implemented + tested** | CONFIRM gate refuses unconfirmed builds; caps split 100 pp / 50 MB; item 0 verbatim incl. the unconfirmed-proposals label; audio rejection; duplicate/incomplete handling; ACT ordering, send-type second-yes; no-ASR self-check test. |
| §4.1 SAF OneDrive sync source | **Implemented (Dart/Kotlin) — CI compile-verified Oct 22, 2026; bundle tested (PC)** | One-tap import/export through the OneDrive app's DocumentsProvider — see the SAF section below. PC bundle build/verify/receive-tolerance pinned by 4 tests. On-device verification against the real OneDrive provider is checklist item 3. |
| §6 reader / home / notes UX | **Implemented (Dart) — CI compile-verified Oct 22, 2026** | All screens written: Today, Item Reader (Document/My Notes/Actions, Done flow), Meeting Mode, Quick Note, Triage, Outbox, Settings, Maintenance, Search, Benchmark, First Run. Verify: CI compile, then AT-01…AT-12 on device. |
| §6.3 page images / §2.7 performance (AT-30) | **Design implemented; seam** | Reader reads PC-shipped PNGs; PdfRenderer fallback caches renders to disk; no per-turn PDF decode. `BlockLayoutEstimator` approximates text-block geometry from extract metrics — true glyph geometry needs an on-device renderer pass (TODO in code). |
| §7 annotation | **Implemented (Dart)** | Stroke capture on the page canvas, normalised coords, JSON layers in SQLite + Working files, undo/erase-all, `_annotated` export. The flattened `_annotated` PDF is a named seam (`AnnotatedPdfFlattener`): v1 exports the stroke-layer JSON; burning ink into a PDF needs the device renderer. |
| §10 transcription | **Implemented (Dart); model seam** | Queue state machine, ≤3-min silence-aware segmenter, battery/thermal/recorder gates, per-segment crash-safe assembly, `Transcriber` interface + sherpa-onnx implementation with the §10 flag ladder (parakeet → whisper → moonshine → zipformer), benchmark screen per §10.4. The model files themselves are a device-side download — v1.9.1 adds the actual downloader (Settings → Diagnostics → Download model; Parakeet files, verified); v1.9.2 fixes its OOM crash by streaming the files one by one instead of decompressing the whole tarball in memory; v1.9.3 adds HTTP Range resume + retries (dropped connections on slow Wi-Fi) and the Diagnostics Out/ probe now lists packet-folder contents; v1.9.4 reader swipe paging + tap-to-select anchored notes, and a shared 'How Packet works' dialog with plain-language Home/Outbox labels; v1.9.5 benchmark no longer crashes on a missing model (guard + logging); v1.9.6 stable release signing (updates install over the last build), model auto-download with Home progress, Actions tab clarity; v1.9.7 Packets library across days + directional sync labels (Get new packets / Send returns to PC) + Outbox grouped by packet; v1.9.8 handwriting-to-text (ML Kit digital ink) + Work/Personal profiles; Gradle signing script fixed after Nov 1 CI failures (explicit java.io/java.util imports) plus a Diagnostics screen (sync layout, inbox scan, model files, mic, queue errors, persisted debug log); v1.9.9 decode moves to a worker isolate (no more ANR on long transcriptions), verbose step-by-step debug logging with a Diagnostics off switch, sync/send double-tap guards, Home newest-packet fallback, and a per-profile sync-folder display; v1.9.10 Downloads import/export (Home 'Import downloaded packet' unzips a browser download into the right Inbox folder, Outbox 'Save returns to Downloads' writes one return zip, packet_receive.py unzips it in In/); v1.9.11 move-attachment now has a 'Move note here' save button, a move-mode banner, and a save confirmation; v1.9.12 Quick Note voice-or-text (typed field + stylus pad + handwriting-to-text + drawing.png in the return) and the model-download brick fix (size-checked renames, recorded expected sizes, quarantine on bad load, launch validation pass, failed jobs re-queued after repair); v1.9.13 CI fix: the Gradle fix worked and the build reached Dart, where it failed on two unterminated string literals in the How-it-works dialog (a double-escaped apostrophe from v1.9.10, masked until now by the Gradle failure) — fixed with double-quoted strings; v1.9.14 Home top buttons: Get new packets and Import downloaded packet are now small AppBar buttons left of the profile selector instead of big body buttons; v1.9.15 pen-mode page lock: writing a horizontal stroke no longer turns the page — the PageView is unscrollable while pen mode is on (footer arrows still turn pages); v1.9.16 bigger Quick Note pad: 420px viewport over a 900px scrollable canvas with a More space button, scroll-locked while writing, undistorted handwriting reading, cropped drawing.png; v1.9.17 transcription-crash hardening: model must be verified-ready before any decode (queue gate + isModelReady false without recorded sizes), stranded transcribing jobs reset on startup, oversized .part files rejected; v1.9.18 crash-loop fix: stranded jobs are marked failed at startup instead of re-queued (the v1.9.17 reset re-crashed every launch), load-phase + memory logging, Delete model button, visible model-not-ready feedback; v1.9.19 Moonshine tiny fallback: the downloader fetches the 118 MB Moonshine tiny model so the engine can be switched in Settings when Parakeet's 652 MB encoder will not load; v1.9.21 Whisper base/small downloadable: the downloader fetches whisper-base (153 MB int8) and whisper-small (358 MB int8) after Moonshine proved too inaccurate (repeats, dropped words); zipformer-small still has no download source; v1.9.22 Delete packet: the Packets library deletes a packet from the device (DB rows in one transaction, folders, audio, return packages) with an unsent-returns warning; the PC's OneDrive copy is untouched; first RTF/WER numbers come from the on-device benchmark; v1.9.23 reader accuracy + visibility + personal PDF builder: ink normalised against the page area (was: whole screen, ~1 inch high), letterbox-aware tap/overlay geometry from the decoded image rect, real PyMuPDF block bboxes through build_extract/parse_extract with estimator fallback to bands (sentence-in-block still estimated), multi-block anchor ranges (end_block_id), Settings 10-second voice check + engine size notes + storage readout (free space 'unknown'), single-note delete (blocked once sent), Outbox pre-send preview, Personal-only on-device PDF->packet builder (pdfrx 2.4.7 exact pin: 2.2.24 pulled pdfrx_engine 0.3.9, which fails compilation under Dart 3.14 on a nullable PdfFileCache access fixed upstream in engine 0.4.3; floors raised to Dart 3.10 / Flutter 3.38; first compile is CI), Home 'Working on' header + packet counts. PC tests 24 passed; no Flutter SDK on the authoring machine, so Dart/Kotlin is first compiled in CI. v1.9.24 build fixes (Nov 22, 2026): the v1.9.23 commit failed CI on two Dart errors (Anchor.region left endBlockId uninitialized; _OverlayPainter._mapRect referenced an undefined size) and Gradle 8.14 below Flutter 3.50.1's 9.3.1 floor — fixed at the cause; toolchain now Gradle 9.5.0, AGP 9.3.1, KGP 2.4.20 with the android.builtInKotlin=false / android.newDsl=false AGP 9 opt-out. No behavior change; first compile is CI. |
| §5 lockdown / Appendix A policy | **Implemented (Kotlin) — CI compile-verified Oct 22, 2026** | Device Owner checks, suspend pass per `policy.json`, DISALLOW_* sets, lock-task allowlist, always-on VPN attempt, PIN (salted SHA-256), 60-min auto-relock, mode logging, BootReceiver re-applies Work Mode. **v1.9 (Oct 22, 2026): the user declined provisioning — these DPM paths ship in the build but are never activated; `applyPolicy` no-ops with an explicit report and modes are in-app states. AT-13/24/25 retired.** |
| §5.3 VPN firewall | **Implemented; TCP is a named seam** | Per-UID default-deny with the Appendix A exceptions; **UDP forwarding implemented** (protect()ed channels, crafted replies). **TCP from allowed apps is dropped + counted** in v1 — a userspace TCP relay is the NetGuard problem and is TODO(device), gated by AT-13 follow-up. IPv6 routes claimed and dropped. |
| §5.4 notifications | **Implemented; heuristic seam** | NotificationListener cancels Outlook entirely and non-meeting Teams in Work Mode. Teams meeting detection uses channel-id + text heuristics — calibrate channel IDs on the real device (AT-37). |
| §12/Appendix C provisioning | **Withdrawn in v1.9** — user decision Oct 22, 2026: no provisioning. Scripts remain in the repo for the record; they are not run. Original status: implemented + syntax-checked | `provision.sh` (account check → APK install → battery exemption → `dpm set-device-owner` → bloat disable pass), `verify_lockdown.sh` (adb checks + explicit MANUAL list for what adb cannot check — never silently passes), `policy.json` source of truth synced into the app asset. |
| Phase 0 gates (§1.2/§3.1) | **OneDrive PASSED Oct 22, 2026 (closed); Teams / Intune informational only** | OneDrive sync without Zscaler — PASSED Oct 22, 2026 (spec §12.4), so the OneDrive gate is closed. The Teams-without-Zscaler and Intune MAM-vs-enrolment items are informational only since v1.9 — Outlook and Teams sign in independently of Packet, so they are ordinary work-app questions, not plan risks or gates. The transports in `sync/` are adapter-shaped so a failure swaps the adapter, not the design (spec §4.3). |

## SAF OneDrive sync source (Oct 22, 2026)

Implemented after the user's Phase 0 results landed: OneDrive works
on the tablet without Zscaler, and employer DLP blocks USB exports
from the work PC — so the manual Files-app copy flow is replaced by
Android Storage Access Framework (SAF) access to the OneDrive app's
DocumentsProvider.

- **Native bridge** (`SafBridge.kt`, channel `packet/saf`, registered
  in `MainActivity`): `pickTree` (ACTION_OPEN_DOCUMENT_TREE +
  `takePersistableUriPermission` read/write), `listChildren`,
  `readFile`, `writeFile` (creates directories, replaces same-named
  files, streams with `openOutputStream("wt")`), `exists`,
  `deleteFile`. Relative paths resolve by walking child listings
  (SAF has no path API). Errors surface as `not_found` / `io_error` /
  `permission_lost`; all IO runs off the main thread.
- **Dart** (`sync/saf_channel.dart`, `sync/sync_source.dart`): a
  `SyncSource` abstraction with `LocalFolderSource` (the original
  local-tree behaviour, unchanged — the offline/test fallback) and
  `SafOneDriveSource`. Config keys: `SYNC_SOURCE=local|saf_onedrive`,
  `SAF_TREE_URI` in `packet.cfg`. First Run offers the choice
  (OneDrive recommended); Settings shows the current source with a
  Change action. The first-run/settings self-test runs against the
  chosen source (SAF: write+read+delete a probe file in the tree).
- **Remote layout** in the granted tree (the `TabletPacket` folder in
  OneDrive): `Out/<packet_id>/` from the PC, `In/` for returns.
- **Import**: Home SYNC stages new/revised packets from `Out/` into
  the local Inbox (revision = packet_pdf_sha256 or generated_at
  changed), then the existing scan → verify → import pipeline runs
  unchanged. Preferred path is the single-file bundle: `manifest.json`
  is read first (it carries the bundle's expected SHA-256), the bundle
  bytes are verified **before** unzipping, and every file is then
  verified against the manifest via `InboxScanner.verifyFolder`. A
  packet folder without a bundle falls back to recursive per-file
  download with the same verification. Any failure deletes the staging
  copy, shows a sync error, and imports nothing.
- **Export**: Outbox SYNC RETURN uploads each ready, valid package to
  `In/<package>/` file-by-file (byte count checked per file), plus
  `In/_state` and `In/_annotated` for parity with the manual copy —
  and only after everything lands marks the packages sent. Any failure
  marks nothing sent.
- **PC side**: `packet_build.py` writes `packet_bundle.zip`
  (ZIP_DEFLATED, paths relative to the packet root) into every packet
  folder and records `bundle: {file, sha256, bytes}` in manifest.json.
  The bundle excludes itself and manifest.json — the manifest ships
  alongside it, which is what makes the SHA recordable at all.
  `packet_common.verify_packet_folder` verifies the bundle's SHA when
  the file is present and tolerates its absence (an unzipped folder
  legitimately has none). `packet_receive.py` needed no change: it
  only reads package directories in `In/` and ignores stray files.
- **Hard rule preserved by construction**: export only ever receives
  directories OutboxManager assembled (text only); no code path reads
  `LocalAudio/`. USB remains unused by the app entirely.

## Decisions taken where the spec left a choice

- **sqflite over drift** for the on-device index: no code generation
  (there is no codegen step anywhere in this build — important when the
  first compile is CI), one less dependency tree on a Helio G80, and
  the schema is small and stable. Documented in `pubspec.yaml`.
- **Recorder writes WAV (PCM16, 16 kHz mono)** instead of .m4a: the
  segmenter and the sherpa pipeline both need sample-accurate PCM, and
  decoding AAC on-device would add a native dependency. Audio files
  are tablet-local only (the audio-never-leaves rule is unaffected);
  storage impact is bounded by the 30-min hard cap and archive rules.
- **PC PDF backend is PyMuPDF-only**: it covers render + extract +
  compose, so reportlab was unnecessary; the stdlib fallback writer
  keeps text-only packets buildable on a bare PC (spec 9.1).
- **State DB lives in app documents**, not literally at
  `TabletPacket/app.db`: Android scoped storage makes an
  arbitrary-filesystem-root SQLite file fragile for an app. Everything
  that crosses devices (packets, returns, `_state`, `_annotated`) uses
  the spec's exact folder contract; `app.db` is internal state.
- **Trigger `text` keeps the sentence's trailing punctuation** (the
  verbatim sentence after the colon); Python and Dart agree, and the
  tests pin it.

## Development model — Route D (user decision, Oct 22, 2026)

**No coding agent runs on the tablet.** The user's work Claude Code
account cannot connect to his personal GitHub, so instead of managing
account mixing, all engineering happens off-device:

- **Larry** (the user's personal Muse assistant, off-device) is the
  engineer: he authors and fixes all code in this repo through the
  user's personal GitHub connection and reads GitHub Actions results
  to drive the compile-fix loop. The CI job performs the
  `flutter create` scaffold merge **in the runner** (generate missing
  template scaffolding in a scratch copy, overlay the authored
  sources, build), so no Flutter toolchain is needed on the tablet.
- **The user personally**, under his own login: places
  `provisioning/build-apk.yml` into `.github/workflows/` via the
  GitHub web UI (once); downloads the APK artifact from GitHub; and
  installs it on the tablet as a standard app. **v1.9: no
  provisioning** — no factory reset, no Termux, no `dpm` step, no
  Maintenance PIN ceremony beyond the in-app PIN he may set.
- **OneDrive boundary:** Larry has no access to the user's work
  OneDrive and must never be connected to it (user standing rule).
  Packet contents, returns, and transcripts never pass through Larry;
  his world is this code-only repo and CI.

## How the build finishes (checklist)

Mapped to spec phases (§14) and acceptance tests (§15):

1. **Bootstrap (Phase 1)**: the user places the workflow file via the
   GitHub web UI (Route D, above), which triggers the first CI run.
   The CI job generates the template scaffolding this hand-authored
   tree lacks (Gradle wrapper jar, launcher icons, `local.properties`
   plumbing) in a scratch copy, overlays the authored sources, and
   builds. Larry reads the Actions result, fixes compile errors in
   the repo, and pushes again — expect sherpa_onnx / record /
   audioplayers API drift to be the main source. `flutter analyze`
   clean is the bar.
2. **First APK → install (v1.9)**: the user downloads the CI APK
   artifact and installs it as a standard app (no provisioning —
   Appendix C's provisioning playbook is withdrawn). AT-24/AT-25 are
   retired; the AT-26 build loop is how every update ships.
3. **Transport (Phase 0/2)**: confirm transport on the real network
   (OneDrive without Zscaler — PASSED Oct 22; Teams without Zscaler
   and the Intune question are now informational only, v1.9 — the
   work apps sign in independently of Packet). AT-36 (Outlook send/receive), AT-37 (Teams
   join + notification classes; calibrate the meeting heuristic).
   **SAF OneDrive source, on-device against the real provider:**
   (a) the tree grant persists across a tablet reboot (sync works
   without re-picking); (b) import of a real PC-built packet via its
   `packet_bundle.zip`, checksums green end-to-end; (c) export
   write-back: a return uploaded from the tablet is visible in
   OneDrive and filed by `packet_receive.py` on the PC; (d) the
   permission-lost path: revoke the grant (OneDrive app data clear /
   folder moved) → the app shows a visible sync error, imports and
   marks nothing, and Settings → Change sync source re-grants or
   falls back to local.
4. **Transcription (Phase 2)**: download the Parakeet int8 model in a
   setup window; run the §10.4 benchmark (Settings → Transcription
   benchmark); record RTF/WER/battery in `benchmark_log.json`; lock
   `TRANSCRIBER` in `packet.cfg`. AT-14…AT-17, AT-40.
5. **Hardware pass (Phase 2/3)**: AT-30 (cold start ≤3 s, cached page
   turn ≤300 ms, item open ≤1 s — measure, don't assume), AT-31
   (overnight queue survival with TCL Smart Manager), AT-32/33
   (midnight cross-over, battery curve), AT-34 (crash/battery-pull
   recovery), AT-35 (virtual-RAM off; charge rate).
6. **Daily-loop acceptance**: AT-01…AT-12, AT-18…AT-23, AT-27…AT-29,
   AT-38/AT-39 (CONFIRM/ACT gates with the real PC scripts).
7. **TCP VPN forwarding** (the named seam in `PacketVpnService`):
   implement the relay behind the existing per-UID decision engine
   only if AT-13 shows allowed apps actually need TCP paths the UDP
   relay doesn't cover; count `droppedTcpAllowed` before/after.

## Layout reminder

Code only — never work data (spec §13). The maintenance PIN, packet
contents, and audio never enter this repo; `provisioning/policy.json`
contains package names and rules only, by design.
