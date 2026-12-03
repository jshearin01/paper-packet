# Packet

Packet is an offline-first work system built around a tablet that
behaves like paper. A PC builds the day's work into a *packet*; the
tablet reads and annotates it offline — pen notes, typed notes, and
voice notes transcribed on the device — and the finished work comes
back as text. Between short PC batches, the tablet needs no computer,
no internet, and no AI thinking about the work.

**Code only. Never commit work data** — no packets, documents, audio,
transcripts, or anything from an employer system. See
`spec/BUILD-SPEC.md`, section 13.

## The offline loop

The day runs in three short PC batches (morning, midday, evening).
Between batches, all reading, annotation, and note-taking happens
offline on the tablet.

1. **Build (PC).** The PC companion (`pc/packet_build.py`) assembles a
   packet from a confirmed item list — nothing is built on an assumed
   scope. Packets are capped at 100 pages / 50 MB, split across
   batches when they exceed a cap. Each packet carries its documents
   as PDFs, page images, text extracts, and a `manifest.json` with a
   SHA-256 for every file.
2. **Sync to the tablet.** In the Work profile, packets move through
   OneDrive: the PC writes to the `TabletPacket/Out/` folder, and the
   app imports them through Android's Storage Access Framework (SAF)
   with checksum verification. A Downloads import/export fallback
   covers tablets where OneDrive does not appear in the system file
   picker.
3. **Read and annotate (tablet, offline).** The reader shows
   pre-rendered page images. Notes can be anchored to a specific
   sentence, written in pen, typed, or spoken. Voice notes are
   recorded on the tablet and transcribed on the tablet (see below);
   the audio itself never leaves the device.
4. **Return (tablet → PC).** Finished work is assembled in the Outbox
   as text-only return packages — transcripts and typed notes, never
   audio — and sent back to the PC's `TabletPacket/In/` folder. The PC
   companion (`pc/packet_receive.py`) files complete packages,
   rejects any package containing audio, and presents returns
   verbatim.

## Route D: engineered off-device

No coding agent runs on the tablet. All engineering happens
off-device, GitHub Actions is the compiler, and the user installs the
CI-built APK on the tablet as a standard app. There is no on-device
build, no on-device agent, and no provisioning step.

Provisioning — the Device Owner lockdown in the original design — was
withdrawn in v1.9 (Oct 22, 2026, the user's decision). The scripts
under `provisioning/` remain in the repo for the record only and are
not run. The policy file (`provisioning/policy.json`, mirrored as an
app asset) now describes intent only: the enforcement machinery
ships in the build but is never activated, and Work Mode /
Maintenance Mode are in-app states.

## Status

The first green CI build was Oct 22, 2026; Dart/Kotlin are
CI compile-verified, and the PC test suite passes (24 tests). See
`DEVELOPMENT.md` for the honest status matrix, including what is
still verified only on a real device: on-device acceptance tests are
still pending.

Phase 0 result: the OneDrive-without-Zscaler test **PASSED** on
Oct 22, 2026 — OneDrive works on the tablet without Zscaler, so the
OneDrive transport is the plan of record. The Teams-without-Zscaler
and Intune questions stopped being gates in v1.9: Outlook and Teams
sign in independently of Packet, so they are ordinary work-app
questions now, not plan risks.

## How to build

Pushing to `main` or a `v*` tag (or a manual workflow run) triggers
`.github/workflows/build-apk.yml`, which builds the Flutter app and
uploads the APK as the `packet-apk` workflow artifact. Download that
artifact and install it on the tablet as a standard app — no
provisioning, no factory reset. Release signing uses a stable
keystore held in GitHub Secrets, never in this repo.

## First run

First run is three steps: choose the sync source and the packet
folder, run a folder read/write self-test, and choose a transcription
model and download it while online. No account creation, no sign-in,
no onboarding carousel. First Run also offers the sync-source choice
(OneDrive via SAF is recommended for the Work profile); Settings
shows the current source and lets you change it, with a self-test
against the chosen source.

## Work / Personal profiles

Work and Personal are fully separate data sets — each has its own
database, its own config file, and its own packet folder — switched
from Home or Settings and remembered across launches. Personal is
local-only by design: it never offers OneDrive, so personal packets
can never land in the work OneDrive. Personal also has its own
on-device PDF-to-packet builder.

## Transcription: on-device only

All transcription happens on the tablet, offline, through
sherpa-onnx. There is no PC transcription tier and no cloud tier.
Work audio never leaves the tablet — not for processing, and not in
a return package. The selectable engines are:

| Engine | Notes |
| --- | --- |
| Parakeet TDT 0.6B v3 (default) | 652 MB encoder; the most accurate candidate, but it may not load on low-memory tablets. |
| Whisper base / Whisper small | int8 builds, 153 MB / 358 MB. |
| Moonshine tiny | 118 MB fallback. |
| Zipformer small | Listed as an option, but it has no configured download source yet and needs model files added manually. |

Models are downloaded on the device (Settings → Diagnostics, or
automatically on launch once setup is done) and verified by size
before use. Switching engines is a setting plus a model download —
no code change, and existing transcripts are never re-generated.

## Layout

- `app/` — the Flutter app (Packet): reader, notes, transcription
  queue, sync, profiles, and the policy module.
- `pc/` — the PC companion: `packet_build` / `packet_receive`, the
  shared contract code, and `WORK-PC-AGENT-PROMPT.md`, the operating
  prompt for the agent on the work PC.
- `provisioning/` — retained for the record only (see Route D above);
  not run.
- `spec/` — the build spec (`BUILD-SPEC.md`), the founding document
  for this repo. Start there. The full spec is split into four parts
  under `spec/` because of a per-file upload limit; read them in order.
- `.github/workflows/build-apk.yml` — the CI workflow that builds the
  APK.
- `DEVELOPMENT.md` — build status, honestly: what ran, what CI
  verified, and the on-device checklist that remains.

## Security

See `SECURITY.md`. In short: never put secrets, credentials, or work
data in an issue, pull request, or commit, and report security
concerns privately. Voice audio never leaves the tablet.
