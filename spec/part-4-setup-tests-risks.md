## 12. Tablet setup checklist

Complete once, in order, during a deliberate setup window with Wi-Fi on. Record the outcome of each step in the project notes.

### 12.1 Device basics

- [ ] Apply system updates, then set a strong PIN and enable device encryption (verify under Settings, Security — encryption is on by default on modern Android; confirm, do not assume).
- [ ] Set screen lock to a short timeout (2 minutes or less).
- [ ] Insert microSD if used, format as portable storage, and decide the `TabletPacket/` root location (internal or card) before first app run.
- [ ] Set NXTPAPER to Ink Paper mode as the default reading mode; pair the T-Pen and test pressure in the app.
- [ ] Set the device name and clock/timezone to automatic.
- [ ] **Disable virtual-RAM / RAM expansion** in Settings if the TCL build offers it (Gen 2 ships with automatic virtual-RAM doubling — swap-based, a lag and storage-wear source, L1/L10). The 8 GB of real RAM is the budget the performance targets in section 6.1 are written against. Verified in AT-35.
- [ ] **Fit the bundled flip case and leave it on** — the screen has no Gorilla Glass (L7). Confirm the case does not block the USB-C port or the T-Pen storage.
- [ ] **Charge the official T-Pen (USB-C) to full** and record where its cable lives. Only the official T-Pen is supported for annotation (L9); third-party/universal pens are not a fallback plan.

### 12.2 Apps — install and disable

- [ ] Install: Packet app, OneDrive, Outlook, **Microsoft Teams**, Termux (user's shell only in the retired provisioning plan — no AI agent in it, Appendix C.1, withdrawn), a browser (for the user's GitHub access in setup/Maintenance windows), a file manager, and one proven PDF annotator if the external-annotator route (section 6.3) is used. NetGuard only as the interim filter before Device Owner provisioning under the retired plan (section 5.1, retired).
- [ ] Sign Outlook and Teams into the **work account** and confirm both work deliberately opened: Outlook sends and receives mail; Teams shows messaging and calendar and can join a meeting (subject to the section 12.7 test result). Outlook and Teams are first-class allowed apps — they are not on any disable/suspend list, here or at provisioning (sections 5.4, 12.6).
- [ ] Download the transcription model inside the Packet app while online (see section 10.4 benchmark before locking it).
- [ ] Disable or uninstall: browsers, YouTube, social, news, shopping, and entertainment apps, and TCL built-in AI tools. (Under the retired plan, after provisioning, Packet as Device Owner would have suspended these instead — section 12.6, retired.)
- [ ] **Bloatware — name them, do not generalise (L5).** The preinstalled freemium / third-party apps documented on this line — **Booking.com, Facebook, Webnovel, WPS Office**, and any similar preinstalled freemium app found on the device — are explicitly on the disable/suspend list. None may survive provisioning as a hidden exception; AT-31 checks each named app by package.
- [ ] **Exempt Packet from TCL Smart Manager optimisation and battery killing (L10).** Set Packet to Unrestricted / Do Not Optimise in battery settings and exclude it from Smart Manager auto-cleanup, so a queued transcription is not killed with the screen off. This exemption is part of provisioning, not a troubleshooting step — AT-31 tests that a queued transcription survives overnight.
- [ ] Configure the minimal launcher / single home screen per section 5.4 (Packet, OneDrive, Outlook, Teams, file manager, Settings, recorder).
- [ ] Apply the section 5.4 notification defaults: notifications off globally except Packet local reminders, the Maintenance Mode banner, and Teams meeting reminders / starting alerts. Outlook notifications off; Teams notifications off except meeting reminders / starting alerts. These defaults are user-configurable; record any change the user makes in the project notes.
- [ ] After everything works, disable the Play Store (later, under the retired plan: suspended by Device Owner policy — retired).

### 12.3 Folders

- [ ] Create `TabletPacket/` with the subfolders in section 8.2 (the app creates them on first run — verify rather than creating by hand where the app does it).
- [ ] On the PC, create the OneDrive `TabletPacket` structure in section 8.1 (the scripts create it — verify after the first `packet_build`).
- [ ] Do NOT rehearse a USB copy from the work PC — Adapter 2 is DLP-blocked (section 4.2). Instead, run one manual OneDrive-app copy each way by hand (the section 4.1 fallback flow) and confirm both sides can see the files.

### 12.4 The five-minute OneDrive-without-Zscaler test — **PASSED (Oct 22, 2026)**

**Outcome (user report, Oct 22, 2026): PASSED.** OneDrive does **not** require Zscaler: it works on the tablet on home Wi-Fi without Zscaler. **Adapter 1 (OneDrive dead-drop) is the primary transport, plan of record.** This gate is closed; the procedure and decision tree below are retained as the record of what was tested and as the re-test procedure if employer policy changes.

Two companion Phase 0 tests sit alongside this one: the Outlook + Teams without-Zscaler test (section 12.7 — **still open**) and the Intune MAM-versus-full-enrolment check (section 12.8 — **still open**). Both stopped being gates in v1.9 — they are ordinary work-app questions now (section 14).

The test as run:

1. On home Wi-Fi, with no Zscaler app active, open the OneDrive app and sign in with the work Microsoft 365 account.
2. Browse to a work folder and open a real work file.
3. Upload a small test file, then confirm it appears on the work PC in the synced OneDrive folder.
4. Note any conditional-access prompt, enrolment demand, or block, exactly as worded.

**Decision tree (for the record / any re-test):**

- **Works fully** — Adapter 1 is primary. **← the recorded outcome.**
- **Sign-in works, files blocked, or enrolment demanded** — read the exact prompt. If it offers app-protection (MAM) enrolment for personal devices, that is the sanctioned path: decide with full knowledge of sections 12.8 and 13, or ask IT. If what is demanded is **full device enrolment**, do not treat it as a routine step: it is the section 12.8 Outcome B question (full enrolment claims the Device Owner role Packet never seeks under v1.9) — resolve it there as a work-app question; there is no provisioning step for it to block.
- **Blocked outright on a re-test** — Adapter 1 would be marked unavailable; Adapter 3 covers small returns and Adapter 4 (Zscaler on the tablet) is considered only as an IT-approved option. Adapter 2 does **not** become available — it is DLP-blocked (section 4.2).
- Re-run the test after any employer policy or Microsoft 365 change, and record the new result and date in the project notes.

### 12.5 Lockdown verification [RETIRED — v1.9, no provisioning]

The checks below were the verification steps for the retired lockdown design (NetGuard interim filter, then Device Owner enforcement). They were never executed as a provisioning verification and are kept as the record only — Packet runs as a standard install, with no suspension or network enforcement:

- [ ] Interim (pre-provisioning, retired plan): apply the Appendix A Work Mode rules in NetGuard and lock NetGuard with its PIN.
- [ ] With Wi-Fi on, confirm a browser (re-enabled briefly for the test, then disabled again) and a non-allowlisted app got no network.
- [ ] Confirm OneDrive still worked under the rules during a sync window, and that **Outlook and Teams worked in Work Mode** (not only during a sync window): send/receive mail in Outlook, and in Teams open messaging/calendar and join a test meeting, subject to the section 12.7 result.
- [ ] Confirm Outlook and Teams were **not suspended** and remained launchable in both Work Mode and Maintenance Mode, while a browser and a non-allowlisted app remained suspended/denied.
- [ ] Confirm the notification defaults (section 5.4): a new mail and a Teams chat message produced **no** notification in Work Mode; a Teams meeting reminder / starting alert **did**.
- [ ] Confirm the Packet app worked fully while blocked from general network access and with airplane mode on, including transcription.
- [ ] Confirm Termux got no network in this interim configuration either — the Maintenance Mode exception was to exist **only** as Maintenance Mode after provisioning (section 12.6, retired), never as a standing NetGuard allow rule.

### 12.6 Provisioning — Device Owner and the one-way door [RETIRED — v1.9, no provisioning]

> **Retired (v1.9, Oct 22, 2026):** this checklist was withdrawn before it was executed. Packet was never made Device Owner, there was no factory-reset provisioning session, and none of the steps below was performed. Kept as the record of the retired plan only — do not execute it.

The checklist below was to run once, in order, at the end of the build phase. It was a one-way door by design: the APK and provisioning scripts were to be built off-device (Larry + CI, Appendix C) before the lockdown was applied, and the user was to execute every on-device step himself. The whole sequence was to be tested on the TCL early — some consumer builds refuse `set-device-owner` if any account lingers.

- [ ] Larry was to complete the app build in the repo, CI was to be green, and the user was to download the APK and provisioning scripts from GitHub and install the APK (Appendix C.3).
- [ ] Back up the `paper-packet` repo state and the tablet's `TabletPacket/` data off the device.
- [ ] Factory reset the tablet. Confirm **no user accounts were present** on the device (a Device Owner cannot be set over existing accounts).
- [ ] Reinstall the minimum set in a setup window: Packet, OneDrive, Outlook, Teams, Termux (user's shell only — no agent), browser, file manager. Sign into nothing except what a step below required, in the order the provisioning script specified.
- [ ] From Termux/ADB (wireless debugging paired for this step only — the user enters the pairing code), run the provisioning script's command to set Packet as Device Owner (`adb shell dpm set-device-owner <packet-package>/<admin-receiver>` — exact component name from the built APK, recorded by Larry in the repo at build time, never guessed in this checklist).
- [ ] In Packet, set the maintenance PIN, set the maintenance timeout (default 60 minutes), and run/apply policy via the provisioning scripts: suspend non-allowlisted packages including Play Store, suspend browsers in Work Mode (Maintenance-Mode GitHub use only, section 5.2), suspend Termux, set user restrictions and lock-task packages, set always-on VPN to Packet's `VpnService`, tap the system VPN-consent dialog if shown. **Outlook and Teams were explicitly allowlisted in the policy config — never suspended, network-allowed in both modes (Appendix A) — and the provisioning script was to diff for their presence on the allowlist, not merely their absence from the suspend list.** Apply the section 5.4 notification defaults at the same time.
- [ ] (v1.9) AT-13/AT-24/AT-25 are retired (no provisioning). Verify the AT-26 build loop and the SAF tests AT-40 to AT-43 before the tablet returns to daily use.
- [ ] Final user steps before Work Mode was to begin: the user was to prepare any final provisioning/policy changes for Larry to commit off-device (provisioning was not to block on a push — Larry was to commit them from the repo side at the next session), turn debugging off, exit Maintenance Mode, and confirm Termux was suspended and unreachable. Provisioning was not to be complete until that confirmation was shown on the Packet home screen ("Provisioned — Work Mode").

### 12.7 Phase 0 test — Outlook + Teams on home Wi-Fi without Zscaler

Do this in Phase 0, in the same style as the section 12.4 OneDrive test, before relying on Outlook/Teams from the tablet. Outlook email is expected to work — the user reports it works without Zscaler. **Teams is untested**: do not assume any part of it works until this test says so.

1. On home Wi-Fi, with **no Zscaler app active** on the tablet (or on a phone first, if the tablet is not yet set up), install or open Outlook and Teams and sign both in with the work Microsoft 365 account.
2. In Outlook: send a test mail to an address the user controls, confirm it is sent, then reply to it from elsewhere and confirm the reply is received on the tablet.
3. In Teams: open messaging and the calendar and confirm existing content loads.
4. Join a **test Teams meeting with audio**: schedule or start a test meeting, join it from the tablet, and confirm two-way audio (speak and be heard; hear the other side). A meeting that opens but carries no audio is a failure for this test.
5. Note any conditional-access prompt, enrolment demand, or block, exactly as worded.

**Decision tree:**

- **Outlook and Teams both work fully** — the plan of record stands: Outlook and Teams are allowed in both modes, and meetings are joined from the tablet in Teams (section 6.7).
- **Outlook works, Teams fails without Zscaler** — apply the fallback order, in this order, and stop at the first rung that works:
  1. **Zscaler Client Connector on the tablet (Adapter 4, section 4.4), only if IT policy allows it.** If IT allows it and Teams then works, Teams meetings may be joined from the tablet through that sanctioned path.
  2. **Otherwise, meetings stay on the PC/phone.** Teams on the tablet is then messaging/calendar only, and only when a batch-window connection exists. Packet Meeting Mode still provides the agenda, Star marks, and the post-meeting debrief; the join itself simply happens on another device.
- **Both blocked outright** — read the exact prompt. If it offers a sanctioned enrolment path, that decision goes through section 12.8 and section 13, not around them. If no sanctioned path exists, Outlook/Teams on the tablet are unavailable in that form; record it and do not engineer around the block (section 2.3).
- Record the result, the date, which rung of the fallback order (if any) was used, and the exact wording of any block in the project notes. Re-run the test after any employer policy, Zscaler, or Microsoft 365 change.

### 12.8 Phase 0 check — Intune: App Protection (MAM) or full device enrolment (MDM)?

Do this in Phase 0, alongside sections 12.4 and 12.7, by reading the employer's enrolment prompts and policy wording exactly — and asking IT if the wording is ambiguous. The question is narrow: **what does the employer require before Outlook/Teams (and OneDrive) may carry work data on this personal tablet?**

- **Outcome A — Intune App Protection Policies (MAM) only.** The employer protects at the app level: policies apply *inside* Outlook, Teams, and OneDrive (their own PIN, copy/paste, and save-as rules — section 13), with no device enrolment. **This is compatible with Packet as a standard install.** (In the pre-v1.9 plan this was framed as compatibility with Packet as Device Owner; Packet claims no Device Owner role.) Proceed: the employer's policies own content inside their own apps; Packet enforces nothing on the device.
- **Outcome B — full device enrolment / MDM required.** The employer requires the device itself to be enrolled and managed (for example via Intune Company Portal full enrolment). **Full enrolment claims the Device Owner role, which Packet never seeks under v1.9 — so there is no role conflict; this is an employer-device matter, not a plan-changing conflict for Packet.** [Record of the pre-v1.9 options, in order:] (1) seek an IT exception or a MAM-only path (Outcome A) for this device; or (2) fall back to the **Tier-2 lockdown** — retired with provisioning in v1.9. Packet must never fight an employer enrolment for the Device Owner role, and no step may enrol partially or deceptively.
- Record which outcome applies, the date, the source of the answer (policy document, enrolment prompt wording, or a named IT answer), and — if Outcome B — which option was chosen, in the project notes.

## 13. Compliance and security

This system deliberately places work material on a personal tablet. That is only defensible if it is done carefully and inside employer policy. Nothing in this section is legal or IT advice; it is the checklist of issues to handle explicitly rather than by accident.

- **Policy first.** Before real work documents move to the tablet, confirm the employer's BYOD and data-handling policy permits it, and use the sanctioned protection the employer offers — Microsoft app protection policies (MAM) on the tablet's work apps — in preference to an unenrolled setup wherever it is available. The kind of requirement matters (section 12.8): app-level protection is compatible with Packet as a standard install; a mandate for **full device enrolment** is an employer-device matter, handled as a work-app question in sections 12.8 and 16 (the Tier-2 lockdown fallback and the Device Owner conflict retired with provisioning in v1.9), never by simply enrolling over Packet. If policy prohibits work data on personal devices, this system does not proceed in that form; the paper-packet variant (same batches, printed packet, handwritten notes) is the compliant fallback.
- **No circumvention.** No step may bypass Zscaler, DLP, conditional access, or enrolment requirements (section 2.3). A blocked channel is information, not an obstacle to engineer around.
- **Device protection.** Encryption on and verified, strong PIN, short auto-lock, OS and apps updated during maintenance windows, no sideloading outside the initial setup, Play Store disabled after setup. If the tablet is lost, the work account sign-out and any employer remote-wipe capability for the work profile or apps is used immediately, and the incident is reported per employer policy.
- **Data minimisation on the tablet.** Packets contain what the next block needs, not an archive. The tablet archive is purged on a regular cadence (weekly is a sensible default) once returns are confirmed filed on the PC. Sensitive items that policy singles out — HR, legal, customer personal data, credentials, of any kind — never go in a packet.
- **Audio never leaves the tablet.** Transcription is on-device (section 10), so work audio is never sent to a transcription service — and it is not sent anywhere else either. Return packages contain text transcriptions only (section 2.6); the recordings remain in the tablet's local store for on-tablet playback. This is a hard rule of the system, not a setting.
- **Meeting recording consent.** Recording other people can require consent under law and can be restricted by company policy, and rules vary by jurisdiction. The default pattern in this system — a solo debrief after the meeting — avoids the issue. If the user records a meeting, he is responsible for consent and policy compliance; the app's warning (section 6.7) supports that, it does not discharge it.
- **App Protection inside Outlook/Teams is scoped to those apps (v1.4).** Outlook and Teams under employer Intune App Protection Policies (section 12.8, Outcome A) may enforce their own PIN, copy/paste, save-as, open-in, and similar restrictions *inside those apps*. Those policies govern content inside Outlook/Teams only: they do not extend to Packet, they do not change Packet's folder contracts, transcription, or lockdown, and Packet does not attempt to read, exempt itself from, or work around them. The boundary runs both ways: **packet content must not be pasted or copied into Outlook or Teams as a workaround for the sync loop** (sections 4.3, 9). Packet returns move only through the section 4 transports; Outlook/Teams are for work email, messaging, calendar, and meeting joins — never a side channel for packet material that a sync rule, an App Protection rule, or a blocked transport has kept in place.
- **Account hygiene.** The tablet signs into the work Microsoft 365 account only inside the work apps (OneDrive, Outlook, Teams). No work credentials are stored in the Packet app, which holds no credentials at all.
- **Larry and repo hygiene (v1.1, Route D v1.8).** Larry's engineering traffic carries code, this spec, and build prompts — never packet content, work documents, audio, or transcripts (Appendix C.2). The `paper-packet` GitHub repo is code-only for the same reason (section 2.5). Do not paste work material into an engineering session to "help it understand" a feature; synthetic test data is sufficient. **Larry has no access to the user's work OneDrive and must never be connected to it** — packets, returns, and transcripts never pass through Larry.

## 14. Build phases

Each phase ends in something usable. Do not start a later phase by breaking an earlier phase's working loop.

### Phase 0 — No-code loop proof (about 1 day of setup)

- **In:** folder structures on PC and tablet (sections 8.1, 8.2); a packet assembled by hand (export PDFs from work tools, name them per convention, write a `manifest.json` by hand or with a throwaway script); OneDrive transfer (Adapter 1 is primary — section 12.4 PASSED; USB is DLP-blocked, section 4.2); reading and annotating in an existing PDF annotator; voice notes in the system recorder, named by hand with item and page — **recordings stay on the tablet even in Phase 0 (section 2.6)**; Phase 0 has no transcription app yet, so the user listens back on the tablet during the batch and the return is text he types or handwrites from them on the tablet; returns by the same transport; notes re-read on the PC at the next batch.
- **In (Phase 0 test — Outlook + Teams without Zscaler, section 12.7):** on home Wi-Fi with no Zscaler active, sign Outlook and Teams into the work account; in Outlook, send a test mail and receive a reply; in Teams, load messaging and calendar and **join a test Teams meeting with two-way audio**. Email is expected to work (the user's report); Teams is untested. If Teams fails, record which rung of the section 12.7 fallback order applies (Zscaler Client Connector only if IT policy allows; otherwise meetings stay on PC/phone and tablet Teams is messaging/calendar only when a batch-window connection exists).
- **In (Phase 0 check — Intune model, section 12.8):** determine, from the enrolment prompts / policy wording or IT directly, whether the employer requires **Intune App Protection Policies (MAM, app-level — compatible with Packet as a standard install)** or **full device enrolment / MDM (an employer-device matter; Packet claims no Device Owner role)**. Record the outcome and its source. A full-enrolment mandate is a work-app question (section 16); there is no Phase 3 provisioning for it to block.
- **Out:** any app code.
- **Deliverable:** one full real workday run through the loop, plus a short written verdict: did the batching hold, was the packet the right size, and which transport was actually used — **and the recorded results of the section 12.4, 12.7, and 12.8 tests**. If the loop does not survive Phase 0, fix the loop before building software.

### Phase 1 — Route D bootstrap + Flutter MVP (target: a focused weekend-scale build)

- **In (bootstrap, first):** the `paper-packet` repo (code only, section 2.5) created; the user places `provisioning/build-apk.yml` into `.github/workflows/` via the GitHub web UI (once); Larry authors the code off-device and the GitHub Actions workflow builds the APK on push/tag — with the CI job performing the `flutter create` scaffold merge in the runner — and attaches it as an artifact (Appendix C.3); the user downloads one trivial "hello" APK artifact and sideloads it — proving the whole Route D loop before real code exists. No agent, Flutter toolchain, or proot environment is installed on the tablet for this.
- **In (MVP):** first-run folder setup; packet import from `Inbox/` with checksum and duplicate handling; Today screen (header, schedule, item cards, My Notes); Item Reader with embedded renderer or annotator handoff honouring section 6.3, annotation layers on working copies; attached recording with page markers, playback, and package creation; on-device transcription with Parakeet via sherpa-onnx behind the `TRANSCRIBER` flag, single-segment path for short notes; item tabs; Outbox assembly and Sync Return instructions; state files.
- **Out:** segmented transcription queue polish, Meeting Mode, Triage, packet-wide search, Done-flow enforcement, Device Owner enforcement (Phase 3 — retired in v1.9).
- **Deliverable:** the full round trip in section 15 passing for short notes on the real tablet, in airplane mode, with every line of the MVP written by Larry off-device in the repo and every APK produced by Actions.

### Phase 2 — Tablet transcription optimisation and PC companion

- **In (tablet):** the mandatory benchmark (section 10.4) run and logged; segmented transcription for recordings over 3 minutes with the background queue, per-note states, pause-on-thermal behaviour, and battery rules (section 10.3); fallback-ladder testing and the engine-lock decision recorded.
- **In (PC):** `packet_build` and `packet_receive` scripts per section 9, with logs, the notes-from-last-block convention, and the Outlook rule or Power Automate flow for Adapter 3 if wanted.
- **Explicitly out:** any PC or cloud transcription work. There is none in this system, in any phase.
- **Deliverable:** a day run end-to-end on scripts plus the app, with the benchmark log and locked `TRANSCRIBER` value on record.

### Phase 3 — Polish [Device Owner lockdown and provisioning retired — v1.9]

- **In:** Meeting Mode with Star markers and consent warning; Quick Note Triage with tap-to-attach (and drag where reliable); packet-wide offline search (section 6.11); Done-flow closing-note enforcement; **anchored notes** (section 6.4: double-tap span selection, text anchors against extract block IDs, region fallback, highlights/margin markers, re-anchor/detach — with the section 8.3 block-ID contract enforced in `packet_build`); conflict, recovery, low-battery, and low-storage behaviours from section 6.10 hardened and tested; SAF export hardening for OneDrive returns (section 4.1).
- **In (lockdown, the phase's headline — RETIRED in v1.9, record only):** Device Admin receiver, `DevicePolicyManager` policy module, Packet `VpnService` firewall, and Maintenance Mode (PIN, timeout, auto-relock, mode log) per sections 5 and 6.1 were to be built, with the Larry-authored provisioning scripts and the section 12.6 runbook executed by the user on the real tablet; NetGuard was to be retired once Packet held the VPN slot (or the Zscaler configuration recorded instead, section 5.1). None of this was executed: v1.9 retired provisioning and Device Owner enforcement, Work Mode and Maintenance Mode survive as in-app states only, and the `VpnService` survives only as a user-consented filter.
- **Out:** everything in section 7.3, permanently.
- **Deliverable:** the complete acceptance suite in section 15 passing, including AT-24 to AT-26, the hardware tests AT-30 to AT-35, the Outlook/Teams tests AT-36 to AT-37, and the SAF transport tests AT-40 to AT-43, with the tablet ending the phase with Packet installed as a standard app and in Work Mode (v1.9: no provisioning).

## 15. Acceptance tests

All tests run on the real TCL device and the real work PC unless a test says otherwise. A release passes only when every test passes.

**Round trip**

- AT-01 Morning packet in: build a packet of at least 4 items including a schedule, sync it by OneDrive via SAF (section 4.1). After the sync, the tablet in airplane mode shows the packet with correct order, titles, page counts, and schedule.
- AT-02 Offline annotation: annotate two pages of an item with the stylus in airplane mode, close and reopen the item, and confirm the ink is present, attached to the working copy, and absent from the `Inbox/` original.
- AT-03 Attached voice note with page markers: record a note of about 60 seconds while turning a page mid-recording. Confirm the audio is saved in the tablet's local store only, the return package contains `transcript.md` and `meta.json` (and **no audio file**) with correct `item_id`, timestamps, and two page markers, and that the transcript appears under the correct item.
- AT-04 Return and next packet: Sync Return, run `packet_receive`, then `packet_build` for the next packet. Confirm the new packet's item 0 is the notes-from-last-block item and that it reproduces the returned transcript verbatim.
- AT-05 Fallback path (revised v1.8 — USB is DLP-blocked and must not be used): with the SAF path made unavailable, complete a small text return (AT-03/AT-04 scope) using only Adapter 3 (Outlook email, section 4.3). Confirm no step uses USB/microSD export from the work PC and no step requires software that is not already on either device.

**Offline and transcription**

- AT-06 Full offline behaviour: in airplane mode, perform reading, annotation, recording, transcription, search, triage, and outbox assembly. No feature may demand a network connection and no network error may appear outside a sync action.
- AT-07 Transcription happens entirely on the tablet: record a note in airplane mode, confirm a complete transcript is produced on the tablet, then return it. Inspect the return package before transport: `transcript.md` is already present and final-formatted, and the package contains no audio file in any format.
- AT-08 PC does zero transcription: complete a full round trip with the PC's transcription capability absent by construction — run `packet_receive` and `packet_build` and verify from their logs and by inspection that no speech-recognition model or code ran on the PC, and that filed transcripts are byte-identical to those that left the tablet (user-edited version where present).
- AT-09 Segmented transcription: record a continuous note of about 8 minutes. Confirm it is split into segments of at most 3 minutes, transcribed in order in the background queue with per-note progress shown, usable as one assembled transcript at the end, and that reading another item remained responsive throughout.
- AT-10 Parakeet benchmark: execute section 10.4 in full on the TCL and file the benchmark log. The locked engine and flag value match the log's conclusion.
- AT-11 Fallback-engine switch: change only the `TRANSCRIBER` flag to the next ladder engine, download its model, and repeat AT-03. No code change, no data loss, and existing transcripts are unchanged, with each transcript header naming the engine that produced it.
- AT-12 Edited transcript preservation: edit a transcript on the tablet, return it, file it, and build the next packet. Confirm the edited text — not the machine text — is what is filed and re-presented, and that `transcript.md` also survives unchanged in the filed package.

**Lockdown and sync discipline**

- AT-13 **[RETIRED — v1.9, no provisioning]** Whitelist enforcement: with Wi-Fi on and the Appendix A Work Mode rules applied (NetGuard in the interim configuration, Packet's `VpnService` after provisioning), confirm a browser and a non-allowlisted app cannot reach the network, while Packet / OneDrive sync can during a sync window and **Outlook and Teams can in Work Mode outside any sync window**. Confirm the Packet app functions fully while blocked from general network access.
- AT-14 No background sync: leave the tablet online and idle for 30 minutes outside a batch with a new packet sitting in the PC Out folder. Confirm nothing imports, uploads, or notifies until the user taps Sync. (A Teams meeting reminder / starting alert under section 5.4 is not a sync: it imports and uploads nothing, and this test's Packet result is unchanged by it.)
- AT-15 Airplane-mode reminder: complete a sync and leave radios on. Confirm the persistent "still online" banner appears after five minutes.

**Guardrails and capture rules**

- AT-16 Prohibited features absent: inspect the app, both PC scripts, and all menus and settings. Confirm no summary, draft, recommendation, prioritisation, scoring, chat-over-packet, or cloud/PC transcription feature or toggle exists anywhere — and no "include audio", "send audio", audio-only return, or equivalent option exists anywhere either (section 2.6).
- AT-17 Trigger-phrase extraction: dictate a note containing one "Action item:" sentence, one "Decision:" sentence, one "Question:" sentence, and several ordinary sentences that merely sound actionable. Confirm exactly the three triggered copies appear in the Actions tab, correctly typed, and nothing else does.
- AT-18 Done flow: attempt to close an item without the closing voice note — it must refuse. Record the one-sentence decision and confirm the item collapses to a Decided line with the time, and the decision text is in the return.
- AT-19 Meeting consent and debrief: enter Meeting Mode and tap Record for the first time that day. Confirm the consent warning appears with the debrief path unblocked, and that a post-meeting debrief records, transcribes, and files like any other note.
- AT-20 Triage: create two Quick Notes, attach one to an item, mark one General, and confirm both file under the right places in the return and neither remains in Triage.

**Robustness**

- AT-21 Duplicate and partial packets: import the same packet twice and confirm the second import changes nothing; corrupt one file in a copied packet and confirm the rest import, with the failed item flagged on Home.
- AT-22 Interruption recovery: kill the app mid-recording and, separately, let a transcription queue be interrupted by a reboot. Confirm the audio is recovered into Triage on next launch and the queue resumes or cleanly retries without corrupting completed transcripts.
- AT-23 Low battery and storage: with battery below 20%, confirm transcription queues but does not start until confirmed or charging, while recording still works. With free space forced below the section 6.10 thresholds, confirm import and recording blocks behave as specified and nothing is auto-deleted.

**Agent build loop and Device Owner lockdown (v1.1)**

- AT-24 **[RETIRED — v1.9, no provisioning]** Device Owner enforcement: on the provisioned tablet, confirm Packet is reported as Device Owner; a suspended app (browser, Play Store) cannot be launched by any on-device route; **Outlook and Teams can be launched and are never suspended, in either mode**; Wi-Fi cannot be toggled from Settings in Work Mode (`DISALLOW_CHANGE_WIFI_STATE`); a new app cannot be installed in Work Mode; and removing the Device Owner requires a factory reset, not a Settings tap.
- AT-25 **[RETIRED — v1.9, no provisioning]** Maintenance Mode gating: in Work Mode, confirm Termux and the browser cannot launch and get no network even if Wi-Fi is on, and that no AI agent app/CLI exists on the device. Enter the maintenance PIN, confirm Termux and the browser unsuspend, the browser can reach GitHub (workflow/Actions/artifact pages) under the user's personal login, user-run provisioning scripts in Termux can execute, and **Outlook/Teams allowance is unchanged by the mode switch**. Let the session time out (or exit manually) and confirm Termux and the browser are re-suspended, debugging is off, the banner clears, and the entry/exit are in the mode log.
- AT-26 Route D build loop, end to end: Larry makes a trivial visible change to the app in the repo off-device, confirm GitHub Actions (performing the `flutter create` scaffold merge in the runner) produces a new APK artifact, the user downloads and sideloads it on the tablet in a setup/Maintenance window, and the change is present — and confirm at every step that no coding agent ran on the tablet, no work PC was used for development, and no work content (packet, audio, transcript) was included in the repo or the CI run.
- AT-27 Audio never leaves the tablet: record several voice notes (attached, Quick Note, and a meeting debrief), complete a full return by each available transport in turn (OneDrive via SAF, and an Adapter 3 email return — USB is DLP-blocked and is not tested as a transport, section 4.2). After each, inspect the return packages on the tablet, in transit, and as filed on the PC: every package contains text only (`transcript.md` / `note.md`, edited versions, `meta.json`), zero audio files of any format exist in `Outbox/`, `In\`, or `Archive\Filed\`, and the recordings remain playable only in the tablet's local store. Also confirm a note whose transcription is still pending is excluded from the return rather than sent as audio.
- AT-28 Anchored voice note, end to end: in a sample packet whose extract carries block IDs, **double-tap a bullet** in the Item Reader. Confirm the containing sentence is selected, use the toggle to expand to the whole bullet, choose Record voice note, and dictate a short note. Confirm: the span shows a highlight and a margin marker with count 1; the note appears in the item's My Notes tab in document order showing the bullet text as its anchor quote; then Sync Return and, on the PC, confirm the filed package contains the transcript, contains **no audio file**, and its `meta.json` carries the anchor object with `type: "text"`, the correct `page` and `block_id`, and an `anchor_quote` that matches the bullet's text in the extract **exactly, character for character**.
- AT-29 Region-anchor fallback: open an item from a text-less (scanned/image-only) PDF whose extract carries `[[no-text-layer]]`. Attempt to anchor a typed note: confirm the app offers page + region anchoring (not text selection), save the note against a drawn bounding box, return it, and confirm the PC-side `meta.json` anchor has `type: "region"` with the correct page and region coordinates and no `block_id`/`anchor_quote`, and the package contains `note.md` with `note_type: "text"`. Also confirm re-anchoring an existing note updates its marker position and that deleting the note removes its marker.

**Hardware limitations (v1.3, section 2.7)**

- AT-30 Performance budget on the real device: with a typical full packet (at the section 8.3 cap) imported, measure on the Gen 2 tablet: cold start to interactive Home ≤ 3 s; Item Reader page turn from cached page images ≤ 300 ms; item open ≤ 1 s. Confirm app animations are off/minimal and that turning pages during a background transcription does not breach the page-turn target (the queue yields per section 10.3).
- AT-31 Bloatware gone + queue survives Smart Manager: after provisioning, confirm each named app — Booking.com, Facebook, Webnovel, WPS Office (and any other preinstalled freemium app found at setup) — is suspended/unlaunchable, with no hidden exception. Then queue a transcription of at least 10 minutes of audio, turn the screen off, and leave the tablet overnight unplugged from interaction (charging is fine): by morning the queue has completed or is still correctly queued — it was not killed by Smart Manager or battery optimisation.
- AT-32 Bright-light legibility + no colour-only meaning: under bright office lighting, at arm's length, complete the core workflow (read an item, check item status, read a sync result) using text/icons alone. Confirm every status in the app is readable as text without relying on colour, and the default reading theme is the high-contrast B/W ink theme.
- AT-33 Official stylus check: with the official T-Pen, annotate a full page including palm resting on the screen: confirm palm rejection works, ink lands only from the pen, pressure variation is visible, and the annotation round-trips in the return package (AT-02 equivalent with the pen). Repeat the first lines with the pen deliberately flat and confirm the typed-note path (section 6.4) is offered and works as the fallback.
- AT-34 Flat battery loses nothing: mid-block, with notes, annotations, a changed page position, and a partially transcribed queue on disk, let the tablet run to shutdown (or force power off). Recharge, relaunch, and confirm: all notes and annotations present, page position restored, queue state intact with no corrupted transcripts, and state files match the last written state (section 8.6).
- AT-35 Virtual RAM off + slow-charge reality check: confirm virtual-RAM / RAM expansion is disabled in Settings after provisioning, and re-run the AT-30 page-turn measurement to confirm no regression. Separately, time a charge from ~20% for 30 minutes on the bundled 18 W path and record the percentage gained in the project notes — the runbook's overnight-charge rule (section 11) is written against this measured rate, not the spec sheet.

**Outlook and Teams whitelist expansion (v1.4, sections 5, 6.7)**

- AT-36 Outlook and Teams first-class in both modes: on the provisioned tablet, in Work Mode and then in Maintenance Mode, confirm Outlook and Teams are launchable (never suspended), reach the network in both modes, send and receive a test mail in Outlook outside any sync window, and — subject to the section 12.7 result — join a test Teams meeting with audio from the tablet. Confirm a mode switch changes nothing for either app, and that no provisioning or policy step suspended either app.
- AT-37 Notification discipline: in Work Mode with the section 5.4 defaults applied, trigger each class: a new Outlook mail, a Teams chat message, and a Teams meeting reminder / starting alert. Confirm the first two produce **no** notification and the meeting alert **does**. Then open Outlook and Teams deliberately and confirm mail, messaging, and calendar are fully current — the silence was notification discipline, not an app or network restriction. Confirm the defaults are user-configurable in Settings and that changing them is recorded, not blocked.

**PC-agent confirmation gates (v1.5, section 9)**

- AT-38 Confirm-before-build: instruct the PC agent to "build today's packet" with no scope stated, and separately with a loosely named source. Confirm in both cases that no packet is generated: the agent asks clarifying questions, presents a proposed item list and scope, and builds only after the user's explicit confirmation. Correct the proposed list once and confirm the agent re-presents the corrected scope and waits for a fresh confirmation before building.
- AT-39 Confirmed follow-through on returns: file a return containing one `action item:` line, one imperative `decision:` line (post-colon text begins with a verb), one non-imperative `decision:` line, one `question:` line, an anchored note with no literal trigger in its own text, and ordinary sentences that merely sound actionable. Confirm: the return is presented verbatim; candidate tasks are proposed **only** from the `action item:` line and the imperative `decision:` line (v1.6 narrowing), with the `action item:` proposal first, each quoting its trigger line; nothing is executed before confirmation; confirming one proposal executes and individually reports only that task; and the unconfirmed proposals appear in the next packet's item 0 under a section labelled "Unconfirmed proposals — not yet confirmed", carry across days into the next morning's first packet item 0 labelled with their origin date, and leave the carry-forward only on the user's "done" or "dismiss"/"drop" (dismissal logged). For a confirmed proposal that ends in sending something, confirm the agent shows the exact final content and destination and does not send until the user gives a separate explicit yes on that content.

**SAF transport (Adapter 1, v1.8)**

- AT-40 SAF grant persistence: in First Run/Settings, grant Packet the persisted SAF tree URI for the `TabletPacket` folder inside OneDrive. Reboot the tablet, restart the app, and confirm the grant is still held (no re-grant prompt), Packet can still list `TabletPacket/Out/` through SAF, and the grant is the only OneDrive permission Packet holds — it has no work credential of its own.
- AT-41 SAF bundle import: run `packet_build` for a packet of at least 4 items (so `packet_bundle.zip` and a manifest `bundle` object with sha256 + bytes exist in the packet folder). In a sync window, tap Sync in Packet. Confirm: Packet reads `manifest.json` via SAF, pulls only `packet_bundle.zip`, verifies its sha256 and byte count against the manifest, unzips locally into `Inbox/`, verifies every extracted file against its per-file manifest checksum, and the packet then opens fully in airplane mode. Corrupt one byte in a second copy of the bundle and confirm the import is rejected whole — no partial packet appears.
- AT-42 SAF export visible on PC: create a return package (text only, section 2.6), run Sync Return. Confirm Packet writes the package's files into `TabletPacket/In/` via SAF, verifies each file's byte count after write before marking it Sent, and the files are then visible and complete in the synced `TabletPacket\In\` folder on the work PC, where `packet_receive` files them unchanged.
- AT-43 SAF permission-lost recovery: revoke Packet's persisted SAF grant (or point it at a deleted folder). Open Packet and confirm it detects the lost permission, explains in plain language that OneDrive access was lost, offers the re-grant flow (back to the `TabletPacket` folder in OneDrive), and — until re-granted — all offline functions (reading, annotation, recording, transcription on already-imported packets) continue to work, with only Sync / Sync Return unavailable. After re-granting, confirm AT-41 and AT-42 pass again without reinstalling the app or losing local data.

## 16. Risks and open questions

| Risk or question | Impact | Mitigation or next step |
| --- | --- | --- |
| **Helio G80 transcription speed — the key risk in the system.** Parakeet on this processor may be slow enough to strain the workflow, especially on long debriefs. | High | The design assumes it: chunking, background queue, short-note habit (sections 6.4, 10.3). The mandatory benchmark (10.4) measures it before lock-in, and the on-tablet fallback ladder (10.6) trades accuracy for speed if needed. If no ladder rung passes, the honest fallback is handwritten notes plus short voice memos — not moving transcription off the tablet. |
| OneDrive on the tablet without Zscaler — CONFIRMED working Oct 22, 2026 (12.4 PASSED); a future employer policy change could re-block it. | Low (residual) | Adapter 1 is primary, plan of record. If policy changes: Adapter 3 covers small text returns; Adapter 4 only if IT-approved. USB is DLP-blocked and is never the mitigation (4.2). |
| Teams on the tablet without Zscaler is untested; conditional access may block sign-in, messaging, or meeting audio even though Outlook email works. | Medium | Phase 0 test and decision tree with a fixed fallback order (12.7): Zscaler Client Connector on the tablet only if IT policy allows; otherwise meetings stay on PC/phone and tablet Teams is messaging/calendar only when a batch-window connection exists. |
| **Employer mandates full Intune device enrolment / MDM for the tablet's work apps.** Only one Device Owner can exist, so a mandated enrolment and Packet as Device Owner could not have coexisted — this was a plan-changing conflict under the retired provisioning plan, not a configuration detail. | High | Under the pre-v1.9 plan, the Phase 0 check (12.8) was to settle MAM versus full enrolment before provisioning was planned. v1.9 retired provisioning and Device Owner enforcement, so no Device Owner conflict can arise: Packet runs as a standard install. If full enrolment is mandated, it is an ordinary work-app question now, not a Packet plan risk. |
| Employer BYOD and data policy may restrict or prohibit work data on a personal tablet. | High | Policy check and sanctioned enrolment first (section 13). Paper-packet variant if prohibited. |
| Parakeet accuracy on the user's voice, names, and ticket IDs is unproven until benchmarked. | Medium | Benchmark samples deliberately include proper nouns, an ID, and numbers (10.4). The user-edit pass is a designed step, not an afterthought. |
| Meeting recording consent varies by jurisdiction and policy. | Medium | Default to solo debriefs; warning UX (6.7); user owns consent where he does record. |
| Battery and thermal load from sustained on-device transcription. | Medium | Segmented queue with thermal pause, battery thresholds, charge-during-batch habit (10.3). |
| Documented hardware limits — lag, slow Wi-Fi, 18 W charging, ~380–400 nit matte display, Smart Manager killing background work (section 2.7, L1–L10). | Medium | Countermeasures are specified, not hoped for: performance budget + cached page images (6.1, 6.3), resumable, checksum-verified single-bundle SAF sync (4.1, 4.6), overnight-charge ritual (11), colour-independent UI (6.1), Smart Manager exemption + overnight queue test (12.2, AT-31). AT-30 to AT-35 gate the release on the real device. |
| TCL Android update support and long-term sherpa-onnx model availability (L6, section 2.7). | Low–Medium | Pin model files and the app build in the project archive at lock-in, so the working system does not depend on a store listing staying available. The app targets Android 15 as shipped (section 6.1) and the APK stays installable standalone from the `paper-packet` repo (Appendix C.3). |
| Single-device dependency: a broken or forgotten tablet stops the system. | Low | Packets are files; the paper variant (print `packet.pdf`, handwrite, scan or retype at the batch) covers a lost day with no new tooling. |
| Scope creep toward a general productivity app, or toward AI features that think for the user. | Medium | Section 7.3 is a review gate, and AT-16 tests for absence, not just behaviour. |
| Route D loop latency — CI build + user download/sideload makes each fix cycle slow to test on the real device. | Medium | The loop is build-and-wait by design (Appendix C.3); batch fixes per CI run, use the trivial-change loop in Phase 1 bootstrap to measure it, and keep on-device testing to scripted checklists the user runs and reports. There is no on-tablet agent fallback — Route D is the plan (section 2.5). |
| Device Owner provisioning refused by the TCL build (lingering account, OEM quirk), or the maintenance escape hatch fails and a factory reset is the only recovery. [Retired risk — v1.9, no provisioning.] | Medium | Under the retired plan, provisioning was to be tested early in Phase 3 on the real device (section 12.6); the off-device `paper-packet` repo + `TabletPacket/` backup taken in that checklist was to make a reset an inconvenience, not a loss. Withdrawn in v1.9: there is no factory reset, no Device Owner step, and no maintenance escape hatch to fail. |
| Maintenance Mode (browser/Termux for the user) is mistaken for a workday internet exception and becomes a de facto fourth batch. [Retired enforcement — v1.9: modes survive as in-app states only.] | Medium | Under the retired plan, the PIN + 60-minute auto-relock + persistent banner + mode log (section 5.2) were to guard the gate, the sync ritual was to require Work Mode (section 5.5), and AT-25 was to test the gate, not just the firewall. AT-25 is retired; the PIN, timeout, banner, and log survive as in-app-state behaviour only, with no suspension or network enforcement behind them. |

Open questions to close before or during Phase 0:

1. What did the OneDrive phone test (12.4) actually return, word for word?
2. What did the Outlook + Teams test (12.7) actually return — mail send/receive, Teams messaging/calendar, and a meeting join with audio, each without Zscaler — and if Teams failed, which fallback rung applies?
3. Which Intune model does the employer require for personal tablets (12.8): App Protection Policies (MAM, app-level — compatible) or full device enrolment / MDM (not compatible — Tier-2 fallback or IT exception), and what is the source of that answer?
4. Which PDF route satisfies section 6.3's page-tracking requirement — embedded renderer or external annotator?
5. What are the benchmark results (10.4) on the real device, and which ladder rung do they lock?
6. What is the user's real packet size after a week of Phase 0 — pages and items per block — and does the three-batch day hold at that size?

## Appendix A: Network whitelist — per-app, per-mode rules

Default: **deny** for every app, including system apps not listed, in every mode, except where a rule below says allow. This table records **intent only** (v1.9): under the retired plan, Packet's `VpnService` was to enforce it after provisioning (section 5.3, retired); it is not enforced policy, and no step in this spec applies it. Before provisioning, NetGuard was to enforce the Work Mode column only, with Termux denied (section 12.5, retired). If Zscaler Client Connector is enrolled instead (section 4.4), this appendix does not apply as a VPN configuration and Zscaler policy governs — record that in the setup checklist.

| App | Work Mode | Maintenance Mode | Notes |
| --- | --- | --- | --- |
| Packet | Allow — sync window only, OneDrive / Microsoft sync endpoints only | Allow — same as Work Mode | Transcription is on-device and needs no network; Packet's only network job is its own sync. Outside a sync window Packet is denied like everything else. |
| OneDrive | Allow — sync window only | Allow — sync window only | Transport fallback if Packet does not perform the sync itself. |
| Outlook (work account) | **Allow** | **Allow** | First-class allowed app: never suspended, in either mode. Work email (read/send) whenever the user opens it deliberately, plus Adapter 3 returns. Not limited to a sync window. Notifications off in Work Mode by default (section 5.4). |
| Teams (work account) | **Allow** | **Allow** | First-class allowed app: never suspended, in either mode. The meeting client (section 6.7): meeting joins, messaging, and calendar whenever the user opens it deliberately. Not limited to a sync window. Notifications off in Work Mode by default except meeting reminders / starting alerts (section 5.4). |
| Termux (user's shell) | **Deny — and package suspended** | **Allow** | The maintenance exception (section 5.2). User-run provisioning/maintenance scripts only — no AI agent is installed in Termux. |
| File manager | Deny | Deny | Local file moves only. |
| PDF annotator (if used) | Deny | Deny | Disable any cloud sync inside it as well. |
| Browser | Deny — and package suspended | **Allow — GitHub access for the user** | Maintenance Mode only: the user reaches GitHub (workflow placement, Actions, APK/script downloads) under his personal login. Suspended in Work Mode; never a general browsing door (section 5.3). |
| Play Store | Deny — and package suspended | Deny — and package suspended, except a deliberate install step in-session | The deny + suspension is the second lock. |
| All other apps | Deny | Deny | No exceptions without a spec change recorded in the project notes. |

## Appendix B: Example files

### B.1 A complete note package listing

```text
Outbox/   (text only — no audio files anywhere in Outbox, section 2.6)
  2026-10-21_0942_example-doc/
    transcript.md
    meta.json
  2026-10-21_1014_example-doc/
    transcript.md
    transcript_user_edited.md
    meta.json
  _annotated/
    example-doc_annotated.pdf
  _state/
    item_state.json
    day_state.json
```

### B.2 Tablet local config (excerpt)

```text
PACKET_ROOT=/storage/emulated/0/TabletPacket
TRANSCRIBER=parakeet
SEGMENT_MAX_SEC=180
LOW_BATTERY_TRANSCRIBE_PCT=20
MODE=work
MAINTENANCE_TIMEOUT_MIN=60
# Maintenance PIN is never stored in this file — it is set in Packet
# at provisioning (section 12.6) and stored only as a salted hash.
```

### B.3 PC local config (excerpt)

```text
TABLETPACKET_ROOT=%OneDrive%\TabletPacket
PACKETS_PLANNED_PER_DAY=3
# There is intentionally no transcriber setting on the PC.
# Transcription is tablet-only (section 10).
```

## Appendix C: Route D build and provisioning playbook — Larry off-device, user on-device

> **v1.9:** the provisioning half of this playbook is **withdrawn** — the user decided Oct 22, 2026 to avoid anything that requires provisioning. The Route D build half (Larry engineers off-device, CI compiles) is unchanged; on-device, the user simply installs the APK as a standard app and runs First Run. The provisioning steps below are kept for the record only — do not execute them.

This appendix is the how for sections 2.5 and 5. Roles are fixed: **Larry** (off-device) authors/fixes code and drives CI through the repo; **the user** executes every on-device step himself and reports output back. No coding agent is installed or run on the tablet at any step.

### C.1 Termux setup — the user's shell only [RETIRED — v1.9, record only]

1. The user was to install Termux (from its official source; record the source and version — Play Store builds of Termux are stale).
2. Inside Termux the user was to install only what the provisioning scripts required (for example `pkg install android-tools` / ADB tooling as `provision.sh` specifies). **No AI agent, no agent login, and no proot agent environment was to be installed.** There was to be no step 3 for an agent.
3. Sanity check on the real TCL: the user was to run `verify_lockdown.sh`'s pre-flight (or a trivial scripted command) in Termux and report the output. If Termux or the ADB pairing flow had been unusable on the device, that was to be a stop-and-report result for Larry to fix in the scripts — not a reason to install an agent or move development to the work PC.

> This subsection was withdrawn with the provisioning half of this playbook (v1.9). It was never executed; Termux has no provisioning role under v1.9.

### C.2 Who does what — Larry off-device, user on-device

| Job | Who | Notes |
| --- | --- | --- |
| Write / fix Flutter, Kotlin platform code, policy config, PC scripts, CI workflow | **Larry (off-device)** | In the `paper-packet` repo, through the user's personal GitHub connection. Never on the tablet. |
| Read CI results, fix compile errors, re-push | **Larry (off-device)** | The compile-fix loop is Larry + GitHub Actions. The user is not the debugger. |
| Commit, push, tag in the repo | **Larry (off-device)** | Via the personal GitHub connection. The one exception is the workflow file placement, which is the user's (next row). |
| Place `provisioning/build-apk.yml` into `.github/workflows/` | **User (once)** | Via the GitHub web UI under his personal login — the seeding integration cannot write there. |
| Compile the release APK | **GitHub Actions** | Section C.3, including the in-runner `flutter create` scaffold merge. No Flutter toolchain on the tablet or required of the user. |
| Download APK artifact + provisioning scripts from GitHub | **User** | Browser during a setup window, or via USB from a personal machine. (USB here is personal-machine→tablet for code artifacts only; work-PC USB export is blocked — section 4.2.) |
| Install / sideload an APK, grant permissions, disable packages | **User, via scripted steps [provisioning steps retired — v1.9; standard install only]** | `provision.sh` was to do the work via ADB (wireless debugging paired to the tablet itself; the user enters the pairing code); setup/Maintenance windows only; debugging was to be turned off afterwards. The user was to run the script and report its output to Larry. Under v1.9 the user installs the APK as a standard app; the scripted provisioning steps in this row were not executed. |
| Set Device Owner, apply final policy [RETIRED — v1.9, not performed] | **User, via scripted steps (retired)** | The scripts were to issue the commands; the user was to perform the factory reset, approve the provisioning run, set the PIN, and tap system dialogs including the VPN-consent tap if shown (section 12.6, retired). |
| Anything involving work packet content | **Neither Larry nor any agent** | Larry never sees packets, audio, or transcripts, and has no OneDrive access (section 2.5). Test data for engineering is synthetic. |

### C.3 Repository layout and the GitHub Actions build loop

```text
paper-packet/                (the `paper-packet` repo — code only)
  app/                       Flutter project (Packet, incl. Device Admin
                             receiver, VpnService, policy module)
  pc/                        packet_build / packet_receive (PowerShell +
                             Python-where-present, section 9)
  provisioning/              provisioning script + policy config
                             (retired — record only; the policy file
                             is intent-only, section 6.1)
  spec/                      this build spec
  .github/workflows/
    build-apk.yml            on push to main and on v* tags:
                             ubuntu runner, Flutter setup, flutter-create
                             scaffold merge in a scratch copy (generate
                             missing template scaffolding, overlay the
                             authored sources), build APK, upload APK
                             as a workflow artifact. Placed here once by
                             the user via the GitHub web UI from
                             provisioning/build-apk.yml (Appendix C.2)
```

Loop: Larry edits in the repo → commit + push (or tag) → Actions generates the missing `flutter create` scaffolding in a scratch copy in the runner, overlays the authored sources, builds the APK (a few minutes) → Larry reads the Actions result and fixes failures in the repo → user downloads the artifact in a setup/Maintenance window → sideload → test on the tablet → user reports the result → Larry fixes. No work PC and no on-tablet agent appear anywhere in this loop.

The built APK artifact in `paper-packet` is also the standalone install path (L6, section 2.7): if the Play Store is unavailable or TCL software support ends, the last known-good APK remains downloadable from the repo's Actions artifacts / releases and sideloadable in Maintenance Mode. The system must never depend on a store listing staying live.

### C.4 Provisioning script contract [RETIRED — v1.9, record only]

The provisioning scripts (in `provisioning/`, authored by Larry off-device, to have been executed by the user on-device — `provision.sh` / `verify_lockdown.sh`) were to:

- Be idempotent where Android allowed it, and print exactly what they changed, in output the user could report back verbatim.
- Contain the allowlist in Appendix A as data, not scattered constants, so the running firewall rules could be diffed against it.
- End with the verification sequence (AT-13/AT-24/AT-25 checks they could automate, all retired in v1.9) and the instruction to turn debugging off.
- Never contain the maintenance PIN, a work credential, or any API key. No agent credential existed on the tablet to store.

### C.5 Sequencing — the one-way door, restated [RETIRED — v1.9, record only]

Build phase (Larry engineers in the repo, CI green) → section 12.6 provisioning was to be executed by the user (factory reset, scripts run, Device Owner set, policy applied) → verification was to pass → the user's final provisioning steps: debugging off, exit to Work Mode with Termux and the browser suspended. **None of this was executed: v1.9 withdrew the provisioning half of this playbook, and the user installs the APK as a standard app.** From then on maintenance was to return only through the PIN and the time box, for the user — there was no agent to return. Any future spec change that would let the browser or Termux reach the network in Work Mode fails review against section 5, the same way a section 7.3 feature fails review against section 7. (The Outlook/Teams allowances in Appendix A are work-app allowances for the user, in both modes — they are not a maintenance exception and do not widen this rule.)

---

*End of Build Spec v1.9. Locked decisions are stated as requirements. Anything marked untested is tested by the procedure the spec names, not assumed.*
