## 1. Purpose, principles, and non-goals

### 1.1 Purpose

Packet replaces continuous computer use with three short, deliberate computer batches per day. Between batches, all reading, annotation, and note-taking happens offline on a matte tablet that behaves like paper, with voice capture attached to the work item it belongs to.

The system must:

1. Deliver a single ordered packet for the next offline block: schedule, documents, tickets, email threads, data, and blank thinking space.
2. Let the user read, annotate with a stylus, and record voice notes without leaving the item he is working on.
3. Return those notes — **transcripts (text only)**, annotations, decisions, and action items he dictated explicitly — to the PC during the next batch. The voice recordings themselves never leave the tablet (section 2.6).
4. Re-present his own notes, verbatim, at the front of the next packet so thinking continues across blocks.

### 1.2 Design principles

- **Offline by default.** The tablet is in airplane mode outside batch windows, apart from deliberate Outlook/Teams use and Teams meetings in Work Mode (section 5). Offline is not a degraded mode; it is the normal mode.
- **Transport-dumb core.** The app's reading/annotation core works on two local folders only: `Inbox/` and `Outbox/`. The sync layer (section 4.1) reaches OneDrive through SAF; transport remains a replaceable layer underneath the core.
- **Manual sync only.** Packet sync is a button the user presses inside a batch window. There is no background Packet sync and no Packet push notification. Outlook/Teams notifications are governed separately in section 5.4 — off by default in Work Mode except Teams meeting reminders / starting alerts.
- **Attachment over collection.** A voice note belongs to an item and a page, not to a generic recorder list — and where the user wants precision, to the exact sentence, paragraph, or bullet it is about, via an anchored note (section 6.4). Unattached notes are an exception that must be triaged the same day.
- **Verbatim over summary.** The system preserves the user's words. It never compresses them into a summary for him to read instead of his own notes.
- **Friction in the right places.** Opening the packet is easy. Leaving the packet for a browser, feed, or social app should be impossible under the lockdown in section 5. Work Outlook and work Teams (section 5) are deliberate work tools, not loopholes: they are allowed apps, opened on purpose, never used as a feed.
- **Re-typing and re-reading are features.** The return loop deliberately surfaces the user's handwritten and spoken decisions back to him. Do not automate that reflection away.

### 1.3 Non-goals

Packet is not:

- A task manager, calendar client, email client, chat client, or document editor. That describes the Packet app itself: work email, Teams messages and calendar, and meeting joins live in the separate allowed apps — Outlook and Teams (section 5) — not inside Packet.
- A meeting assistant that joins, summarises, or acts on meetings autonomously. The user joins meetings himself in Teams (section 6.7); Packet never joins for him.
- A second brain, knowledge base, or long-term search product beyond the current packet.
- A cloud service. v1 has no Packet server, no Packet account, and no Packet analytics.
- A general Android launcher or tablet productivity suite.

## 2. Hard constraints

These constraints are non-negotiable. A design that violates one of them is out of spec, even if it is technically better.

### 2.1 Target tablet

| Property | Value |
| --- | --- |
| Device | TCL NXTPAPER 11 Gen 2 |
| Operating system | Android 15 |
| Display | 11 inch, 1920 x 1200, matte NXTPAPER LCD |
| Display mode used | Ink Paper mode (black and white) as default for reading |
| Processor | MediaTek Helio G80 |
| Memory | 8 GB RAM |
| Storage | 128 GB internal plus microSD expansion |
| Wi-Fi | Wi-Fi 5, dual-band 802.11 a/b/g/n/ac |
| Bluetooth | Bluetooth 5.0 |
| Port | USB-C 2.0 |
| Stylus | TCL T-Pen, 4096 pressure levels |
| Battery | 8000 mAh |

Implications:

- The Helio G80 is a low-power processor. On-device speech recognition must be scoped to short notes and must be benchmarked on the real device (see section 10.4). Do not promise real-time transcription of long recordings on the tablet.
- USB-C 2.0 exists on the device, but work-PC → tablet USB transfer is **not** a transport in this system: employer DLP blocks file exports to external devices (section 2.3, Adapter 2 blocked-by-policy in section 4.2).
- Bluetooth file transfer is not a transport in this spec. Bluetooth Classic throughput makes it unsuitable for packets, and no Bluetooth transfer app may be assumed on the PC side.

### 2.2 Work PC

- Windows PC, provided and managed by the employer.
- Always connected through the Zscaler VPN while working.
- **The user cannot install any applications on the work PC.** No exceptions, no portable-executable workarounds.
- Only pre-installed and built-in channels may be used on the PC: the existing OneDrive sync client and folder, Outlook and Outlook on the web, PowerShell, and Python only where it is already present through existing Codex or Claude Code tooling. USB/MTP export to external devices is blocked by employer DLP (section 2.3) and is not a channel.

Prohibited PC-side transports, because they require an install:

- LocalSend
- Syncthing and Syncthing-Fork on the PC
- Quick Share for Windows
- Any new file-transfer, sync, or VPN utility

### 2.3 Network and accounts

- Work happens on home Wi-Fi.
- The user can sign a personal tablet into his work Microsoft 365 account.
- Outlook email on the tablet works without Zscaler on the tablet. This is confirmed by the user's experience.
- **Work Outlook and work Microsoft Teams are first-class allowed apps on the tablet** (section 5, Appendix A): the user must be able to read and send work email in Outlook and to join and attend Teams meetings, use Teams messaging, and see the Teams calendar from the tablet. They are signed in with the work account, are never suspended by Packet, and are network-allowed in both Work Mode and Maintenance Mode.
- **Teams on the tablet without Zscaler is untested.** Outlook is expected to work (above); whether Teams sign-in, messaging, and a meeting join with audio work on home Wi-Fi without Zscaler is not known. Phase 0 includes an explicit test for this (section 12.7), in the same style as the OneDrive test in section 12.4. If Teams fails without Zscaler, the fallback order in section 12.7 applies: Zscaler Client Connector on the tablet only if IT policy allows it; otherwise meetings stay on the PC/phone and Teams on the tablet is messaging/calendar only when a batch-window connection exists.
- **Intune requirement is undetermined and must be checked in Phase 0** (section 12.8): if the employer requires only Intune App Protection Policies (MAM — app-level protection), that is compatible with Packet as a standard install (the Device Owner question was retired in v1.9). If the employer requires full device enrolment / MDM, that is an employer-device matter, not a Packet conflict — Packet claims no Device Owner role — and section 12.8 and section 16 treat it as a work-app question.
- Other Microsoft 365 services on the tablet may require Zscaler or may be blocked by conditional access. **OneDrive on the tablet without Zscaler is CONFIRMED (user report, Oct 22, 2026): the section 12.4 Phase 0 test PASSED — OneDrive works on the tablet without Zscaler, and Adapter 1 (OneDrive dead-drop, section 4.1) is the primary transport, plan of record.**
- **Employer DLP blocks file exports from the work PC to external devices (user report, Oct 22, 2026).** USB-C cable transfer and microSD export from the work PC are therefore unavailable (Adapter 2 is blocked-by-policy, section 4.2). This is not a channel to engineer around.
- No step in this spec may circumvent Zscaler, data loss prevention (DLP), conditional access, or any other employer policy. If a channel is blocked, use a channel that is allowed, or stop and confirm policy — do not engineer around the block.

### 2.4 Cognitive constraint

The user is reducing AI use on purpose. A feature that thinks for him — summarising, drafting, recommending, prioritising, or auto-extracting meaning he did not explicitly dictate — violates the product even if he could turn it off. Section 7 lists prohibited features explicitly. They are out of scope, not backlog items.

### 2.5 Development host — Route D: no coding agent runs on the tablet at all

- **Route D (v1.8, user decision Oct 22, 2026).** Rationale, in one line: the user's work Claude Code account cannot connect to his personal GitHub, and rather than manage any account mixing, all engineering happens off the device.
- **Larry is the engineer, off-device.** Larry — the user's personal Muse assistant, not running on the tablet and not running under any work account — authors and fixes all code in the `paper-packet` repo through the user's personal GitHub connection: the Flutter app, the Device Owner policy and provisioning scripts (both retired in v1.9, kept for the record), and the PC companion scripts (delivered to the PC as files — the work PC never becomes a dev host). Larry reads GitHub Actions results to drive the compile-fix loop.
- **GitHub Actions is the compiler, and CI does the scaffold merge.** No Flutter toolchain is needed on the tablet or by the user. The CI job itself performs the `flutter create` scaffold merge in the runner: it generates the missing template scaffolding in a scratch copy, overlays the authored sources from the repo, and builds the APK (Appendix C.3).
- **No coding agent on the tablet — of any kind.** No Claude Code, Codex, Grok-class CLI, or any other AI agent is installed on the tablet; no agent account (work or personal) is used on the tablet; no proot Ubuntu agent environment is set up for an agent. There is no on-tablet agent to log in, suspend, or exception — Termux's role is defined below, and Appendix C contains no agent-install steps.
- **Termux is the user's shell only.** Termux on the tablet is the user's provisioning/maintenance shell in the retired provisioning plan only: in that plan he would have run the provisioning and maintenance scripts (`provision.sh` / `verify_lockdown.sh`) in it himself. Under v1.9 there is no provisioning (section 5, v1.9 supersession), so this is record only. It contains no AI agent. Termux remains suspended in Work Mode exactly as before (section 5) — there is no agent to suspend; the suspension now guards the shell itself.
- **The user personally performs every on-device and GitHub step**, under his own login: (1) placing `provisioning/build-apk.yml` into `.github/workflows/` via the GitHub web UI — once (the integration that seeds the repo cannot write there); (2) downloading the APK artifact and the provisioning scripts from GitHub — browser during a setup window, or via USB from a personal machine; (3) executing the on-device provisioning checklist with his own fingers (Appendix C): install Termux, run the provisioning scripts, enter the wireless-debugging pairing code, set the Maintenance PIN, tap system dialogs, sideload APKs.
- **The repository contains code only.** The `paper-packet` repo (code only, on the user's personal GitHub account) holds the Packet source, this spec, and CI workflows. It must never contain work documents, packets, audio, transcripts, or any employer data. GitHub Actions therefore never sees work content.
- **OneDrive boundary — Larry never touches work OneDrive (standing rule).** Muse/Larry has **no access** to the user's work OneDrive and must **never be connected to it**. Packet contents, returns, and transcripts never pass through Larry. Larry's world is the code-only repo and CI — nothing else.
- **The work PC's only jobs remain section 9:** set up / build the day's packet and file returns. No development, no transcription on the PC for this system.

### 2.6 Audio never leaves the tablet — hard rule, not a setting

- **Voice recordings stay on the tablet. Always.** A return package contains the note's text only: `transcript.md`, `transcript_user_edited.md` where present, and `meta.json`. It never contains an audio file, in any format, under any filename.
- This is **not** a user preference, a tablet option, a sync setting, or a per-note choice. There is no toggle to build, no "include audio" checkbox, no audio-only return, and no exception for USB, email, or a pending transcription. A build that adds any such option fails review against this section.
- Audio lives only in the tablet's local store, where it serves local playback and stays available if the user wants to re-listen on the tablet. Transcription (section 10) reads it there; nothing copies it into `Outbox/`, an email attachment, or any other off-tablet location.
- If a note has no finished transcript, it is **not returnable yet** — it stays on the tablet until transcription completes (section 10.3). An unfinished note is never returned "as audio instead".

### 2.7 Documented hardware limitations — and what this spec does about them

The NXTPAPER 11 line is a budget matte LCD tablet, not a fast e-ink device. The limitations below are documented in independent reviews and owner reports researched Oct 21, 2026 (Amazon reviews were not used — Amazon blocks automated access; sources are review publications and owner reviews mirrored elsewhere). They are treated as **design inputs, not surprises**: each one has a binding countermeasure in this spec, cross-referenced in the last column. If a countermeasure and a limitation conflict in implementation, the countermeasure wins — it exists because the limitation is real.

| # | Limitation | Source (as researched Oct 21, 2026) | Applies to | Countermeasure in this spec |
| --- | --- | --- | --- | --- |
| L1 | Weak performance / lag — sluggish navigation, stutter opening and scrolling apps, app-switch lag; weak Mali-G52 GPU; 6 GB RAM judged insufficient by an owner reviewer | PCMag ("sluggish performance"); Pocket-lint ("performance woes"); Digital Trends ("noticeable lag and stutter"); Trusted Reviews ("Poor performance"); shopabunda-mirrored Amazon customer review (Gen 2, "occasional stutter"); vergelijk.nl owner review (Gen 2, app-switch lag) | Both (Gen 2 Helio G80 mitigates, does not fix) | Performance budget as acceptance criteria (section 6.1, AT-30); pre-rendered / disk-cached page images — never decode heavy PDFs live on every turn (sections 6.3, 8.3); animations off/minimal (section 6.1); single-threaded transcription that yields to reading/recording (section 10.3); packet size/page caps with large documents split across batches (section 8.3) |
| L2 | Slow / wobbly Wi-Fi — slow speeds; reviewer had trouble connecting during setup | PCMag (Gen 1, "slow Wi-Fi speeds"); Digital Trends (setup connection trouble); later-model coverage noting the original was criticised for "wobbly Wi-Fi" | Both (documented on Gen 1, assumed present until disproven on Gen 2) | Resumable, per-file checksum-verified sync with explicit retry and per-file progress (section 4.6); 5 GHz home SSID + sync while plugged in (section 11); single-bundle SAF import (`packet_bundle.zip`, section 4.1) so one verified pull replaces many fetches; USB is DLP-blocked and is not a fallback (sections 4.2, 4.6) |
| L3 | Very slow charging — 18 W on both generations | Trusted Reviews ("achingly slow charge speeds"); Digital Trends ("excruciatingly slow charging"); Gen 2 cons lists ("slow 18W charging") | Both | Overnight-charge ritual (section 11); battery shown on the sync screen with a <30% pre-batch warning (sections 6.2, 11); no benchmarks or builds unplugged (sections 10.4, 11) |
| L4 | Display limits — claimed 500 nits but measured ~380–400 nits peak; poor in direct sunlight; matte layer diffuses light and hurts angled legibility; slight text-clarity loss vs glass; fingerprints/smudges despite anti-fingerprint claims; poor colour accuracy (average Delta E 4.59 measured); muted colours; 60 Hz only | Expert Reviews (brightness, Delta E 4.59, colour); Trusted Reviews (brightness); review consensus on matte diffusion, clarity, and smudging | Both (measurements are Gen 1; the matte construction is shared) | Never encode meaning by colour alone — status is always text/icon as well (section 6.1); high-contrast B/W ink reading theme is the default (sections 2.1, 6.1); minimum body font size + high-DPI rendering rule for packet PDFs (section 8.4); bright-light legibility acceptance test (AT-32); in-app reading-mode control instead of relying on the system tile (section 6.3) |
| L5 | Bloatware — preinstalled freemium / third-party apps | Expert Reviews; Trusted Reviews; owner reviews ("comes with a lot of freemium apps") — named examples: Booking.com, Facebook, Webnovel, WPS Office | Both | The retired provisioning / Device Owner suspend list named these apps explicitly (section 12.2); the suspend-everything-except-allowlist rule (section 5.4) was the backstop, and AT-31 (retired) was to verify none survived as hidden exceptions |
| L6 | Limited long-term software support — major OS upgrades may be limited vs Samsung/Lenovo | Review consensus (Gen 1 / Gen 2 coverage) | Both | App targets Android 15 APIs as shipped only; no dependency on future OS features (section 6.1); security patches and Play updates only inside Maintenance Mode (section 5.2); the APK stays installable standalone from the `paper-packet` repo if Play is unavailable (Appendix C.3) |
| L7 | No Gorilla Glass — scratch exposure; Gen 2 weight 500 g | Gen 2 cons lists | Gen 2 (no Gorilla Glass); weight is Gen 2 | Bundled flip case is mandatory in the provisioning checklist (section 12.1); no countermeasure can lighten the device — reading posture is a runbook note (section 11) |
| L8 | No physical NXTPAPER mode switch — mode changes only via quick-settings tile | Gen 2 Amazon customer review (mirrored) | Gen 2 | The app sets and keeps its own reading mode in-app (section 6.3); the workflow never depends on the user finding the system quick-tile mid-block |
| L9 | Stylus path matters — Gen 1 T-Pen often not bundled; universal/third-party pens give a poor writing experience; the official T-Pen is the good path. Gen 2 bundles the T-Pen and it is USB-C rechargeable, so it can be flat when needed | Owner reviews (Gen 1 pen experience); Gen 2 bundle / spec coverage | Both (bundle differs: Gen 1 often unbundled, Gen 2 bundled) | Official T-Pen only (sections 2.1, 12.1); keep it charged — checklist item (section 12.1); typed-note fallback exists if the pen is flat (section 6.4); palm-rejection / stylus annotation acceptance check with the official pen (AT-33) |
| L10 | Battery reality — 8000 mAh is good for reading, but this is an LCD, not e-ink: general-use battery life called "lacklustre"; standby drain is real; TCL's own manual pushes closing background apps, and TCL Smart Manager aggressively optimises/kills background apps — a direct risk to any background transcription queue | Tech Advisor (Gen 1 battery "lacklustre" under general use); TCL manual guidance; Smart Manager behaviour in owner coverage | Both | Airplane mode in Work Mode doubles as the standby-drain countermeasure (section 5.5); Packet is exempted from Smart Manager optimisation / battery killing at provisioning (section 12.2) with an overnight queue-survival test (AT-31); transcription pauses on low battery (section 10.3); end-of-day state is always on disk so a flat battery loses nothing (section 8.6, AT-34); virtual-RAM expansion disabled at provisioning — swap is a lag and wear source, not free RAM (section 12.1, AT-35) |

Notes on the evidence:

- Gen 2 mitigations are real but partial: 8 GB RAM plus automatic virtual-RAM doubling (Notebookcheck launch coverage) helps headroom, but the virtual RAM is swap-based and is itself a lag/wear source — which is why section 12.1 disables it rather than celebrating it.
- Brightness and colour figures (~380–400 nits measured, Delta E 4.59) are Gen 1 measurements. Gen 2 uses the same matte-LCD approach, so this spec designs to the measured numbers, not the 500-nit claim, until the real device is measured.
- Nothing in this table changes the locked decisions in sections 2.1–2.6. It constrains *how* the app is built to survive the hardware it must run on.


## 3. System architecture

### 3.1 Components

```text
WORK PC (Windows, Zscaler, no installs — packet setup only, section 9)
  packet_build script  ── writes ──>  OneDrive\...\TabletPacket\Out\
  packet_receive script <─ reads ───  OneDrive\...\TabletPacket\In\ (filing, verbatim
                                      presentation, confirmed follow-through — section 9.3)
  (PC does NO transcription and NO development — sections 2.5, 10)
                    │
                    │  Transport adapters (section 4)
                    │  1. OneDrive via SAF  2. (USB — DLP-blocked)
                    │  3. Outlook email   4. Zscaler on tablet (optional)
                    ▼
TABLET (TCL NXTPAPER 11 Gen 2, offline by default — NOT a dev host)
  TabletPacket/Inbox/   ──>  Packet app (Flutter, standard install)  ──>  TabletPacket/Outbox/
  Packet app local store: SQLite + Working/ copies + annotation data
  Packet app does not enforce the whitelist: the section 5 enforcement
  design (VpnService firewall + DevicePolicyManager restrictions) was
  retired in v1.9 — Work Mode and Maintenance Mode are in-app states only
  Outlook (work account) + Teams (work account) — first-class allowed
  apps: never suspended, network-allowed in both modes (section 5,
  Appendix A). Teams is the meeting client (section 6.7).
  Termux — user's provisioning/maintenance shell only, NO AI agent
  in it (SUSPENDED in Work Mode; unsuspended only in PIN/time-boxed
  Maintenance Mode, section 5.2)
                    │
                    │  User only (personal login): downloads APK +
                    │  provisioning scripts from GitHub (browser in a
                    │  setup/Maintenance window, or via USB)
                    ▼
GITHUB (`paper-packet` repo, code only — never work data)
  Larry (off-device, personal Muse) authors/fixes code via the
  personal GitHub connection; GitHub Actions (Linux runner) does the
  flutter-create scaffold merge + builds the APK artifact (Appendix C)
```

### 3.2 Separation of concerns

- **Packet app** owns: importing a packet from `Inbox/`, presenting items, annotation on working copies, recording, **all transcription (on-device, section 10)**, item state, triage, assembling return packages in `Outbox/`, **and the lockdown enforcement as Device Owner (retired in v1.9 — section 5)** (firewall, package suspension, user restrictions, Maintenance Mode gating — kept as the record of the retired design; Work Mode / Maintenance Mode gating survives as in-app states only).
- **Transport** owns: moving files between the PC folders and the tablet folders. The folder contract is unchanged; in v1.1 the Packet app may additionally perform the OneDrive sync itself during a manual sync window, and its network access is limited to that sync by its own firewall rules (section 5.3). There is still no background sync.
- **Outlook and Teams (work account)** own: work email (Outlook), and Teams messaging, calendar, and meeting joins (Teams). They are separate Microsoft apps, allowed in both modes and never suspended (section 5). They own no packet data: they are not a transport, not a sync loop, and not a place packet content is copied to (sections 4.3, 13).
- **Larry (off-device, personal Muse)** owns: authoring and fixing all code and policy in the repo, and reading GitHub Actions results to drive the compile-fix loop. Larry never runs on the tablet, never uses a work account there, and has no access to work OneDrive (section 2.5).
- **User (on-device)** owns: every on-device step — downloading the APK and provisioning scripts, running them in Termux, the pairing code, the PIN, system dialogs, and sideloading (Appendix C). Termux is his shell only; it holds no agent.
- **GitHub Actions** owns: compiling the APK — including the `flutter create` scaffold merge in the runner — from the repo source Larry pushes. It receives code only, never work content (section 2.5).
- **PC companion** owns: confirming packet scope with the user before any build (section 9.2 — clarifying questions and an explicit confirmation of the item list and scope; it never builds on an assumed scope), building packets, extracting searchable text from source documents, filing and archiving returned packages exactly as received, presenting returns verbatim, proposing candidate PC-side tasks grounded only in the user's verbatim trigger lines and executing only the tasks the user confirms (section 9.3), and preparing the notes-from-last-block item from the tablet-produced transcripts. **The PC never transcribes, re-transcribes, or replaces a transcript.**

This separation exists so a blocked transport does not require an app rebuild. OneDrive-on-tablet has passed its test (section 12.4); if a future policy change blocks it, Adapter 3 covers small text returns while the transport layer is reworked — USB does not become an option (section 4.2).

### 3.3 Offline requirement

Every app feature except the explicit Sync and Sync Return actions must work with radios off: reading, annotation, recording, playback, transcription, search within the packet, triage, and outbox assembly. The app must not show network error states outside a sync action, because being offline is the expected state.

### 3.4 Local data stores on the tablet

- Filesystem: packet files, working copies, audio (tablet-local only, never copied into a return package — section 2.6), transcripts, annotation layers (section 8.2).
- SQLite database: item state, note metadata, page markers, trigger tags, triage state, sync log. Audio and PDFs live on the filesystem; the database stores paths and metadata only.
- No cloud database, no remote configuration, no telemetry endpoint.

## 4. Transport design

Transports are adapters tried in the priority order below. v1 must implement Adapter 1. Adapter 2 is **blocked-by-policy and unavailable** (DLP, section 2.3) — it is retained in this section only to record that fact. Adapter 3 is the remaining fallback, required for text-only returns if the user wants it; it can ship in Phase 2. Adapter 4 is configuration, not code.

### 4.1 Adapter 1 — OneDrive for Business dead-drop (primary, plan of record — confirmed Oct 22, 2026)

**PC side — no install, no networking code.** OneDrive is already installed and syncing. The `packet_build` script simply writes files into the synced folder:

```text
OneDrive\<Company>\TabletPacket\Out\<packet_id>\
```

OneDrive carries the files through the employer's approved Microsoft 365 path. The script never calls the OneDrive or Microsoft Graph API in v1.

**Tablet side — SAF (plan of record, v1.8).** The Packet app does not rely on the user copying files in the OneDrive app. It connects to OneDrive through Android's **Storage Access Framework (SAF)**:

1. Sign the OneDrive Android app into the work Microsoft 365 account (OneDrive's DocumentsProvider handles authentication, download, and upload behind SAF — Packet never sees or stores the work credential).
2. **One-time persisted tree grant:** in Packet's First Run / Settings, the user grants Packet a persisted SAF tree URI for the `TabletPacket` folder inside OneDrive (`ACTION_OPEN_DOCUMENT_TREE` with persistable URI permission). The grant must survive reboot and app restart (AT-40); if it is ever lost, Packet detects it and walks the user through re-granting (AT-43) — it never fails silently.
3. **Import:** in a batch window (Wi-Fi on, sync window open), the user taps Sync in Packet. Packet lists `TabletPacket/Out/<packet_id>/` through SAF, pulls the single **`packet_bundle.zip`** for that packet (section 8.3), verifies its **sha256 and byte count against `manifest.json`** (read via SAF first), then unzips it locally into `Inbox/<packet_id>/` and verifies the extracted files against the manifest checksum list. One bundle per packet is the import unit — no per-file SAF fetch storm over slow Wi-Fi.
4. **Working copies (read-only caveat preserved):** the app **copies** each item file from `Inbox/` into `Working/<packet_id>/` on import and never annotates the `Inbox/` original. All annotation layers, transcripts, and state attach to the working copy. Return packages are new files assembled in `Outbox/`. Nothing ever writes back into an `Inbox/` file or into the `Out/` tree.
5. **Export (return direction):** during a batch window, Packet writes each return package's files into **`TabletPacket/In/` via SAF**, then verifies each written file by **byte count** (re-reading the SAF document's size/length after write) before marking the package Sent. Return packages are text-only by construction (section 2.6): `Outbox/` never contains an audio file to write. The user confirms the export result shown in Packet before leaving the batch — no separate OneDrive-app upload step exists in the normal flow.

**Fallback — manual OneDrive-app copy (only if SAF misbehaves on the real device).** Sign into the OneDrive app, mark the current packet folder **Keep Offline**, wait for download, copy the packet into a local folder Packet points at, and for returns upload `Outbox/` contents to `TabletPacket\In\` in the OneDrive app manually. This flow is the documented fallback, not the plan of record; if it has to be used, record why in the project notes so the SAF defect gets fixed.

**Status.** OneDrive without Zscaler is **confirmed working (section 12.4 PASSED, Oct 22, 2026)**, so Adapter 1 is primary. If a future employer policy change blocks it, Adapter 3 covers small text returns and Adapter 4 is considered only as an IT-approved option — Adapter 2 does **not** become available (it is DLP-blocked, section 4.2).

### 4.2 Adapter 2 — USB-C cable / microSD — **BLOCKED BY POLICY, UNAVAILABLE**

- **Status (Oct 22, 2026): unavailable.** The work PC's employer DLP **blocks file exports to external devices**. Copying a packet from the work PC to the tablet (or to a microSD card) by USB-C/MTP is therefore prohibited in practice, regardless of technical feasibility.
- This adapter is **not** a fallback, **not** a morning ritual, and **not** the answer above any size threshold. Any earlier language to that effect is superseded by this section. Do not build, test, or rehearse a work-PC USB flow, and do not engineer around the DLP block (section 2.3).
- The only USB use that remains in this system is unrelated to work data: a **personal machine** may transfer code artifacts (APK, provisioning scripts) the user downloaded from GitHub to the tablet (Appendix C.2). No packet, return, work document, or transcript ever moves by USB.
- Fallback ordering is therefore: **Adapter 1 (OneDrive/SAF) primary → Adapter 3 (Outlook, small text returns) → Adapter 4 (Zscaler on tablet, IT-approved only)**. There is no cable fallback for work content.

### 4.3 Adapter 3 — Outlook email (small and text returns)

Use email for returns that are small, urgent, or text-only — for example a single decision transcript needed before the next full batch. This adapter is only Outlook's Packet-related use: Outlook is also the user's first-class work email app on the tablet (section 5), and ordinary work email in Outlook needs no Packet involvement. Packet content still must not be pasted into Outlook (or Teams) as a workaround for the sync loop (section 13).

- The app assembles the return package, then offers **Share via Outlook**. The user sends it to his own work address with the subject tag:

```text
[TABLET RETURN] <date> <packet_id> <note_id>
```

- PC side, a rule created in Outlook on the web or a Power Automate flow — both no-install, account-side configuration — saves attachments from messages with `[TABLET RETURN]` in the subject into the OneDrive `TabletPacket\In\` folder, where `packet_receive` picks them up.
- Email is not a transport for the morning packet. Attachment limits, threading, and version confusion make it unsuitable for a multi-document packet. Do not build packet-by-email.
- The same tag convention is the audit trail: every emailed return is findable by searching the tag.

### 4.4 Adapter 4 — Zscaler Client Connector on the tablet (optional, policy-gated)

If OneDrive and other Microsoft 365 services are blocked on the tablet without Zscaler, the sanctioned option is to enrol the tablet in Zscaler Client Connector for Android, if and only if employer IT policy allows personal-device enrolment. This is an IT decision, not a user workaround. Side effects to state to the user before enrolment: employer visibility and filtering on that device consistent with the employer's Zscaler policy. The Packet app requires no changes if this adapter is adopted; the tablet simply reaches OneDrive through Zscaler. This adapter is also fallback 1 for Teams if the Phase 0 Teams test (section 12.7) fails — adopted for Teams only under the same IT-policy condition, and never engineered around a block.

### 4.5 What transport must never do

- No background sync of any adapter. OneDrive's own background behaviour on the tablet should be constrained by the lockdown in section 5 as far as the platform allows, and the workflow rule stands regardless: the user only relies on files he has explicitly synced inside a batch window.
- No transport may modify a file in transit. Packets are verified by file count and the manifest checksum list after import (section 8.3).
- No transport may be added that requires a PC install. A future transport proposal must state, in its first line, what it installs on the PC. If the answer is not "nothing", it is rejected.

### 4.6 Sync resilience on slow Wi-Fi (L2)

The tablet's Wi-Fi is slow and, on Gen 1, was criticised as wobbly (section 2.7, L2). Sync is therefore designed to fail gracefully, not to assume a clean transfer:

- **Resumable and verified per file.** Every file transfer is verified against the manifest checksum list (section 8.3) after arrival. A failed or partial file is re-fetched on its own; a packet is importable once its files verify, and one bad file never blocks the rest (section 6.10).
- **Explicit retry with visible progress.** The sync screen shows per-file progress (file name, bytes / total, verified or retrying) and a Retry action for failed files. There is no silent background retry loop — the user sees what moved and what did not before leaving the batch window.
- **No USB escape hatch (v1.8).** Adapter 2 is DLP-blocked (section 4.2), so a large packet does not change transport — it changes scheduling: the caps in section 8.3 (100 pages / 50 MB) and batch splitting keep every packet SAF-syncable, and a big sync simply starts earlier in the batch window, plugged in.
- **Sync while plugged in, on 5 GHz.** Batch syncs happen on the home 5 GHz SSID with the charger connected (section 11), so a slow transfer never competes with a draining battery. The single-bundle import (section 4.1) is the main mitigation: one `packet_bundle.zip` pull through SAF, verified once, instead of many small fetches.


