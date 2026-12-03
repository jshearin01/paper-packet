## 5. Tablet lockdown and whitelist [RETIRED — v1.9]

> **v1.9 supersession (Oct 22, 2026):** the user has decided to avoid anything that requires provisioning. The Device Owner enforcement model specified in this section is **retired** — no suspension of other apps, no DISALLOW_* restrictions, no lock-task, no always-on lockdown VPN. Work Mode and Maintenance Mode survive as in-app states only (section 5.2's PIN, timeout, and mode logging), the VpnService survives as a user-consented filter, and Appendix A records intent, not enforcement. The remainder of this section is kept as the record of the retired design.

The retired design whitelisted **apps**, not websites. It was to have been created by Larry as code — provisioning scripts plus Device Owner policy inside the Packet app (Appendix C) — and applied on-device by the user running those scripts, not by hand-tapping settings. The user's manual steps would have been the provisioning checklist in section 12.6 / Appendix C: factory reset, running the scripts in Termux, entering the wireless-debugging pairing code, one `adb shell dpm set-device-owner` approval, the system VPN-consent tap if Android showed one, and setting the maintenance PIN.

**The rule, stated once and applied everywhere below in the retired design: after lockdown, the only internet paths on this tablet were to have been (1) the Packet app / OneDrive sync, (2) Microsoft Outlook (work account), (3) Microsoft Teams (work account), and (4) the Maintenance Mode exception — the user's browser (GitHub artifact/workflow access) and user-operated Termux (running provisioning/maintenance scripts) — and path (4) was to exist only inside Maintenance Mode.** Paths (2) and (3) were allowed in both Work Mode and Maintenance Mode, and Outlook and Teams were never to be suspended. Everything else was to be denied, in every mode, permanently unless the user changed this spec. No coding agent ran on the tablet, so no path existed for one (section 2.5, Route D).

### 5.1 Enforcement model — Packet as Device Owner (retired plan of record)

A normal Android app cannot do what this section required. Since Android 10, ordinary apps cannot toggle Wi-Fi, firewall other apps, or disable packages; those powers are reserved to Device Owner, Profile Owner, and system apps. Termux alone (a sandboxed app) therefore could not have applied the whitelist by itself either. The retired design used each tier for what it could actually do:

- **Provisioning phase — user + ADB (temporary):** in Termux the user would have paired to the tablet's own wireless debugging (Android 11+, entering the pairing code himself) and run the provisioning scripts, which would have used the shell to install APKs, grant/revoke permissions, and `pm disable-user` browsers and feed apps. This was reversible and user-undoable, so it was a provisioning convenience, not the lockdown. Its last job would have been turning debugging back off.
- **Locked phase — Packet app as Device Owner (the retired lockdown):** Packet would have declared a Device Admin receiver and been set as Device Owner on a freshly factory-reset tablet with no accounts present (`adb shell dpm set-device-owner`, section 12.6). As Device Owner, Packet would have got the reserved powers this spec required:
  - Suspend or hide packages — Termux, Play Store, browsers, and every non-allowlisted app could have been made unlaunchable, not merely offline. Outlook and Teams were allowlisted: this power was never to be applied to them, in either mode.
  - Lock-task (kiosk) pinning for Packet during work blocks, granted to itself.
  - User restrictions including `DISALLOW_CHANGE_WIFI_STATE`, `DISALLOW_CONFIG_WIFI`, `DISALLOW_INSTALL_APPS`, `DISALLOW_ADD_USER`, and `DISALLOW_DEBUGGING_FEATURES` outside Maintenance Mode.
  - An always-on VPN routed to Packet's own `VpnService`, which would have implemented the per-app, per-mode firewall in section 5.3 in code — replacing borrowed NetGuard configuration as the plan of record.
  - A PIN-gated escape hatch (section 5.2), because a Device Owner normally cannot be removed without a factory reset — that friction was wanted, and the maintenance PIN was how updates were to happen without it.
- **Interim / fallback — NetGuard (the Tier-2 lockdown):** before the Device Owner build existed (Phase 0/early Phase 1), NetGuard with the Appendix A rules was an acceptable interim filter. It was not the end state. This non-Device-Owner configuration — NetGuard filter plus manual settings discipline, with Packet *not* as Device Owner — was also the **Tier-2 lockdown fallback** named in sections 12.8 and 16: the standing configuration to use if a mandated full Intune device enrolment had to own the Device Owner role instead of Packet. Platform limit: Android allows one VPN-slot app at a time, so NetGuard, Packet's `VpnService`, and Zscaler Client Connector (Adapter 4) were mutually exclusive — the setup checklist was to record which one held the slot, and if Zscaler was enrolled, Zscaler policy was the filter and Packet's VPN was stood down by configuration.

### 5.2 Two modes — Work Mode (default) and Maintenance Mode (user maintenance exception) [retired enforcement; modes survive as in-app states only]

The retired whitelist was modal. There were exactly two modes, switched only inside Packet's Settings behind the maintenance PIN. The mode structure — PIN gate, timeout, banner, and mode log — survives as in-app states (see the v1.9 banner above); the suspension and network-enforcement entries in the table below are the retired record and were never applied:

|  | Work Mode — the normal state | Maintenance / Build Mode — the exception |
| --- | --- | --- |
| Purpose | The offline workday: read, annotate, record, transcribe | Update, provision, maintain: the user was to download APKs/scripts from GitHub in his browser, run provisioning/maintenance scripts in Termux, sideload APKs, change policy. No coding agent was to run here — engineering was off-device (section 2.5, Route D) |
| Network — Packet / OneDrive | Allowed **only during a manual sync window** (section 5.5), and only to OneDrive / Microsoft sync endpoints | Allowed, same sync restriction |
| Network — OneDrive app | Allowed only during a manual sync window (OneDrive is the sync fallback) | Allowed |
| Network — Outlook (work account) | **Allowed. Not suspended.** The user could read and send work email whenever he opened Outlook deliberately, not only during a sync window; Adapter 3 returns (section 4.3) were one use among others | **Allowed. Not suspended.** Same as Work Mode |
| Network — Teams (work account) | **Allowed. Not suspended.** The user could join and attend Teams meetings, and use Teams messaging and calendar, whenever he opened Teams deliberately | **Allowed. Not suspended.** Same as Work Mode |
| Network — Termux (user's shell) | **Denied. Termux was to be suspended by the Device Owner — it could not even launch.** | **Allowed.** Termux was to be unsuspended and its UID allowlisted in the firewall (section 5.3), for user-run provisioning/maintenance scripts only — no AI agent was installed in it |
| Network — Browser | **Denied — and package suspended** | **Allowed — GitHub only in practice.** Unsuspended only in Maintenance Mode so the user could reach GitHub (workflow placement, Actions, APK/script downloads) under his personal login. This was the one Maintenance-Mode browser allowance in the design; it was to end on exit |
| Network — every other app | Denied | Denied — maintenance was to widen access for the user's browser (GitHub) and user-operated Termux only, never for feeds, stores, or any other app |
| Debugging features | Disallowed by user restriction | Allowed only if the maintenance task needed ADB; re-disallowed on exit |
| Play Store | Suspended | Suspended, except a deliberate app-install step inside the session |
| Exit | — | Auto-relock at timeout (default 60 minutes, set at provisioning) or on manual Exit; on exit Termux was to be re-suspended, debugging turned off, the firewall returned to Work Mode rules, and the exit logged |

Rules (as specified for the retired design; the PIN, banner, timeout, and logging rules survive as in-app-state behaviour):

- Outlook and Teams were never to be suspended in either mode, and switching modes was never to change their network allowance. Maintenance Mode was to widen access for the user's browser (GitHub) and user-operated Termux only — it was not to widen, narrow, suspend, or unsuspend Outlook or Teams.
- Entry required the maintenance PIN, entered in Packet. No PIN, no maintenance — a moment of weakness could not become a browsing session, a shell session, or a settings change without deliberate effort.
- While Maintenance Mode was active, Packet was to show a persistent banner with the mode and the time remaining. There was to be no silent or indefinite maintenance state.
- There was **no resident coding agent** in either mode (Route D, section 2.5). Nothing on the tablet round-tripped to an AI provider. Maintenance Mode existed so the *user* could fetch a CI-built APK / scripts from GitHub and run them — the engineering that produced them happened off-device, in the repo, before the session started.
- Termux was to be a permanent resident under suspension: present, usable in maintenance, and unreachable in Work Mode. The suspension was to guard the shell itself, not an agent inside it.
- Every mode entry and exit was to be written to Packet's local sync/mode log (timestamp, duration). The log is data for the user, not a behavioural score (see section 8.6).

### 5.3 Network whitelist — per-app firewall in Packet's VpnService [RETIRED]

Packet's `VpnService` was to implement a default-deny firewall keyed by app UID, applying Appendix A (Appendix A now records intent, not enforcement):

- **Work Mode:** allow Packet (sync endpoints only, sync window only), OneDrive (sync window only), Outlook (allowed — both modes, not limited to a sync window), and Teams (allowed — both modes, not limited to a sync window). Deny Termux and deny everything else, including system apps not listed.
- **Maintenance Mode:** additionally allow the Termux UID and the browser UID. Outlook and Teams were to remain allowed exactly as in Work Mode — maintenance was to neither add nor remove anything for them. Termux's allowance was for user-run provisioning/maintenance scripts (which might fetch script dependencies the provisioning step named). The browser's allowance existed for one purpose: the user's GitHub access (workflow placement, Actions runs, APK/script downloads) under his personal login. No AI provider, package-registry, or agent traffic was to exist on the tablet, because no agent ran there.
- **No general browsing was to exist in Work Mode, and Maintenance Mode browsing was a GitHub door, not a web door.** The browser was to be suspended in Work Mode. In Maintenance Mode it was to be allowed so the user could operate GitHub; using it as a general web/feed browser inside a maintenance session was out of spec, and the session's PIN gate, time box, banner, and log (section 5.2) were the controls that were to keep it deliberate.
- Domain-level restriction inside the Packet UID (Microsoft sync endpoints only) was a defence-in-depth goal for the Packet app's own traffic; the per-app deny for everything else was the load-bearing rule and was to pass AT-13/AT-24 even if endpoint filtering was coarse in v1.

### 5.4 Apps and system settings [RETIRED — record only]

The retired design specified:

- Suspend (Device Owner) or disable/uninstall where Android permits: YouTube, Gmail personal account access in a browser context, social and news apps, and TCL's built-in AI tools and assistants. Browsers: suspended in Work Mode; unsuspended **only in Maintenance Mode** for the user's GitHub access (section 5.2) — never a Work Mode app, never a general browsing door. **Outlook and Teams were not on this list and were never to be added to it** — not by provisioning, not by a policy edit, and not as a troubleshooting step.
- **First-class allowed apps — Outlook and Teams (work account):** installed, signed in with the work account, present on the home screen, and **never suspended or hidden in either mode**. Their network access was to be allowed in Work Mode and Maintenance Mode (section 5.3, Appendix A), so the user could read and send work email and join and attend Teams meetings from the tablet.
- Termux: installed permanently, **suspended in Work Mode**, unsuspended only in Maintenance Mode (section 5.2). It was the user's provisioning/maintenance shell only — no AI agent was ever to be installed in it. Never to be uninstalled as part of lockdown — it was how the user was to apply updates and re-provision.
- Play Store: suspended after provisioning. Re-enabling it was to happen only inside Maintenance Mode as a deliberate step.
- Notifications — the default, user-configurable: in Work Mode, notifications were to be off globally except for the Packet app's local, non-network reminders (for example a triage reminder), its Maintenance Mode banner, and **Teams meeting reminders / starting (join) alerts — the one Outlook/Teams notification class allowed in Work Mode**. Outlook notifications were to be **off** in Work Mode (no new-mail alerts), and Teams notifications were to be **off** except meeting reminders / starting alerts (no chat, message, or other push chatter during offline blocks). Notification silence was not an app restriction: Outlook and Teams were to work fully — mail, messaging, calendar, and meeting joins — whenever the user opened them deliberately. The user might change these notification defaults in Settings; the defaults above were what provisioning was to apply.
- Launcher: a minimal launcher or the stock launcher reduced to a single home screen showing only: Packet, OneDrive, Outlook, Teams, a file manager, Settings, and the system recorder as a fallback. Termux was not to appear in Work Mode (it was to be suspended); it was to appear in Maintenance Mode. No widgets with feeds, headlines, or search boxes.
- Search: disable the Google search bar and in-app web search surfaces where the settings allowed it.
- Auto-update: apps were to update only inside Maintenance Mode, not silently in the background during the workday.
- Wi-Fi state: in Work Mode the user restriction `DISALLOW_CHANGE_WIFI_STATE` was to apply; the sync ritual (section 5.5) was to turn Wi-Fi on as part of entering a sync window via Packet, rather than leaving Wi-Fi state as a free Settings toggle.

### 5.5 The sync ritual — the actual enforcement [RETIRED — record only]

Software lockdown was to support a behavioural rule; it was not to replace it. The ritual below is kept as the record of the retired design; the surviving in-app Work Mode / Maintenance Mode states (section 5.2) carry no enforcement:

1. Batch window starts: computer work happens on the PC. Confirm the tablet is in **Work Mode** — if a Maintenance session is somehow still active, exit it first; sync was never to happen from Maintenance Mode in the normal ritual.
2. Sync: Wi-Fi on via Packet's sync window, sync performed, completion verified on the tablet.
3. Airplane mode on. The Packet app home screen shows the airplane-mode indicator state (section 6.2). If radios were still on five minutes after a sync completed, the app was to show a persistent banner: "Still online — turn on airplane mode to start the block."
4. Laptop closed. Offline block begins.

There was to be no background Packet push or sync at any other time. Maintenance Mode was not a sync exception and not a fourth batch: it was for building and updating the system, scheduled deliberately, outside the three-batch work rhythm. If a design needed another exception to this rule, the exception was wrong.

Outlook/Teams use was not sync and was not a batch exception either. A Teams meeting, or a deliberate Outlook/Teams check in Work Mode, was allowed use: the retired firewall was to allow both apps in Work Mode (section 5.3). When such use needed a connection, the user was to turn Wi-Fi on (or airplane mode off) for that use and return to airplane mode afterwards. Their allowed notifications did not change the ritual — only Teams meeting reminders / starting alerts might surface during a block (section 5.4).

## 6. Tablet app — screens, states, and interactions

### 6.1 Technology and foundations

- **Framework:** Flutter, single codebase, Android target only in v1. Reason: the sherpa-onnx speech recognition library ships a Flutter package, so recording, on-device transcription, folder watching, and UI live in one LLM-assistable codebase. A native Kotlin build is acceptable only if it meets every behaviour in this section; do not choose it for v1 without a reason recorded in the project notes.
- **Storage:** SQLite for metadata and state; filesystem for PDFs, audio (`.m4a`, AAC), transcripts (Markdown), and annotation layers (JSON plus rendered overlays). Use the `TabletPacket/` directory chosen by the user on first run, stored via Android's Storage Access Framework so the location survives on internal storage or microSD.
- **Device Owner and firewall components (v1.1, mandatory in the retired plan) [RETIRED — v1.9]:** a Device Admin receiver (`DeviceAdminReceiver`) so Packet could be set as Device Owner (section 5.1); a `VpnService` implementing the Appendix A firewall; a policy module wrapping `DevicePolicyManager` (suspend/unsuspend packages, lock-task, user restrictions, always-on VPN) with every policy value declared in one config file the provisioning script could diff against the running device; and a **Maintenance screen** (PIN entry, session countdown, Exit button, mode log) implementing section 5.2. The components ship in the build but are never activated (section 5, v1.9 supersession); in the retired plan, if Packet was not Device Owner (pre-provisioning builds), these screens showed a plain "Not provisioned — lockdown not enforced" state and never pretended the whitelist was active.
- **First run:** a three-step setup only — choose the `TabletPacket/` folder, run a folder read/write self-test, choose the transcription model and download it while online. No account creation, no sign-in, no onboarding carousel. There is no Device Owner provisioning step (section 12.6, retired in v1.9), and there never was one in first run.
- **Orientation and input:** portrait and landscape both supported; reading defaults to the orientation the document was authored in. All primary actions must be reachable by touch and stylus. No gesture-only actions for Record, Done, or Sync.
- **Visual design:** high-contrast black on white, optimised for Ink Paper mode. No colour-dependent meaning — status is always also a text label (mandatory, not stylistic: measured colour accuracy on this panel is poor, Delta E 4.59 average — section 2.7, L4). Minimum touch target 48 dp. No animations longer than a fade. No infinite scroll anywhere.
- **Performance budget — binding acceptance criteria (L1, section 2.7):** on the real Gen 2 device with a typical packet loaded: cold start to interactive Home in **3 seconds or less**; page turn in the Item Reader in **300 ms or less** from cached page images (section 6.3); item open in **1 second or less**. These are measured in AT-30, not aspirations. To meet them: animations are off or minimal throughout the app UI (60 Hz panel + weak Mali-G52 GPU — section 2.7, L1/L4), lists are paginated rather than virtualised infinite scroll, and no work is done on the UI thread that can be queued.
- **Android version ceiling (L6):** target Android 15 APIs as shipped on this device only. Do not adopt APIs or behaviours that require a future OS upgrade, a Play Services update, or a vendor feature TCL may never ship. If a library requires more, replace the library.

### 6.2 Screen 1 — Home / Today

The only home screen. Layout, top to bottom:

**Header (always visible):**

- Date in full, for example "Tuesday, October 21"
- Packet indicator: "Packet 2 of 3" from the manifest, or "No packet imported"
- Last synced time: "Synced 12:30" or "Not synced today"
- Airplane-mode indicator: "Airplane mode: ON" with a check, or "Online" in a warning style
- Battery indicator: percentage as text (for example "Battery: 64%"), and on the sync screen a plain warning when below 30%: "Battery low — charge before this batch if you can. A full charge takes hours on this tablet." (L3, section 2.7)

**Schedule section:** the day's meetings as a vertical timeline from `manifest.schedule`. Each row: start–end time, title, location or link label (links are inert offline — display text only), and a **Meeting Mode** button for the current or next meeting. Past meetings are dimmed but tappable.

**Work Items section:** numbered cards in manifest order. Each card shows:

- Order number and title
- Type label: PRD, Ticket, Email, Meeting, Data, or Note
- Source label as supplied in the manifest, for example "SharePoint" or "Jira"
- Page count
- Status pill as text: Not started, Reading, Decided, or Parked
- Count of voice notes and handwritten pages attached to this item

Tapping a card opens the Item Reader. Long-pressing a card offers only: Park item, Unpark item.

**My Notes section:** every capture made today, in chronological order, across all items: voice notes with duration and first line of transcript, handwritten pages, and closing decision notes. Tapping one opens its item at the relevant tab and page.

**Actions (fixed at the bottom of the screen):**

- **SYNC** — large button. Imports any new packet found in `Inbox/` and reports exactly what arrived: "Packet 3: 5 items, 38 pages." Disabled with an explanatory label when `Inbox/` holds nothing new.
- **+ Quick Note** — starts an unattached voice capture (section 6.8).
- **Outbox (n)** — opens the Outbox screen, with the count of packages ready to return.
- **Triage (n)** — appears only when unattached notes exist.

**States:** empty (no packet — show only Sync, Quick Note, and yesterday's archive link), single packet, multiple packets in one day (packets stack; items from earlier packets remain accessible under a packet switcher in the header), and end-of-day (all items Decided or Parked — show a plain completion line with counts, no streaks, scores, or celebratory graphics).

### 6.3 Screen 2 — Item Reader

- Opens the item's working-copy PDF full-screen, rendered in black and white to match Ink Paper mode.
- **Persistent top bar, never hidden:** Back | item title (truncated) | Record | Done.
- **Footer:** "Page 7 of 14", previous and next page buttons, and a page scrubber. Page position is saved continuously and restored on re-entry.
- **Annotation:** stylus ink on the working copy. Ink is stored as a separate annotation layer (per-page stroke data), never burned into the `Inbox/` original. Eraser and undo are required; colour selection is not — black ink only in v1. Annotation layers are included in the return package as both the stroke data and a flattened annotated PDF.
- **Bookmarks:** a bookmark button drops a named-by-page bookmark, listed under the item's Document tab.
- **Anchored notes:** double-tapping text in the reader starts the anchored-note flow (sentence selected by default, expandable to the whole paragraph/bullet) — fully specified in section 6.4, Anchored notes. Anchored spans render with a subtle highlight and a margin marker in this reader.
- **Reading mode is in-app (L8):** the reader sets and keeps its own Ink Paper / high-contrast reading presentation inside Packet. The workflow must never depend on the user opening the system quick-settings tile to change NXTPAPER mode mid-block — Gen 2 has no physical mode switch (section 2.7, L8).
- **Page rendering — never decode heavy PDFs live on every turn (L1):** `packet_build` ALSO ships pre-rendered page images at device resolution (1920 x 1200, compressed for the matte screen) alongside each item PDF (section 8.3), and the reader displays those images. Where pre-rendered images are absent (ad-hoc imports), the app renders each page **once** on first open and disk-caches the bitmap; subsequent turns read the cache. Live PDF decoding is a first-open fallback only, never the steady-state page-turn path.
- **PDF engine:** do **not** build a custom PDF renderer in v1. Integrate a proven embedded Flutter PDF renderer with an annotation overlay, or hand off viewing to a proven external annotator for display while keeping Packet as the system of record for state, recording, and returns. Whichever route is chosen, these behaviours are mandatory: Packet retains the persistent top bar with Record and Done, page position is tracked by Packet (needed for page markers), and the annotated result returns to Packet's `Working/` folder. If an external annotator cannot satisfy page tracking, embed the renderer — page markers are not optional.
- **Offline search within the item:** search runs against the PC-supplied text extract for that item (section 8.3), listing matching pages; tapping a result jumps to that page. See also section 6.11 for packet-wide search.

### 6.4 Recording — attached voice notes

Recording exists inside an item, inside a meeting, or as a Quick Note. There is no standalone recorder screen in normal navigation.

**Starting.** Tap **Record** in the Item Reader top bar or in an item's My Notes tab. Recording starts immediately — no naming dialog, no settings. At start, the app stamps the note with `item_id`, the current page, and the local timestamp.

**While recording.** A slim recording bar overlays the reader without covering the page:

- Elapsed timer and live waveform
- Pause and Stop buttons (large; usable while holding the tablet)
- The user can keep reading: turning a page during recording inserts a **page marker** `{t_sec, page}` into the note metadata. Flipping back also inserts a marker. Markers are how a transcript sentence later links to a page.

**Stopping.** Tap Stop. The audio is saved as `.m4a` in the note's **tablet-local** store immediately, before transcription is attempted, so a transcription failure can never lose audio. That local file is for playback on the tablet only — it is never copied into a return package (section 2.6). Transcription then runs on-device (section 10) and the note appears **inline under that item**, in its My Notes tab and in Home's My Notes section:

```text
Voice note — 0:48 — pages 7–8 — 09:42        [Play]
"The rollout dates don't account for the freeze in December.
 Action item: ask Priya for the actual freeze calendar
 before I approve this."
[Edit with pen]  [Re-record]  [Delete]
```

**Playback.** Inline player with play/pause, scrub bar, and speed toggle (1x, 1.5x, 2x). Tapping a page marker in the transcript view jumps the reader to that page.

**Editing.** Edit with pen (or keyboard if attached) creates `transcript_user_edited.md`. The machine transcript (`transcript.md`) is never destroyed; the user-edited version is a separate file and is the final version downstream (section 10.5). Re-record keeps the old note, marked superseded, until the user deletes it — never silently replace the local audio. Delete requires a confirmation and deletes the note's local record, its transcript files, and its anchor if it has one (section 6.4, Anchored notes).

**Duration guidance.** The UI encourages short notes: at 3 minutes a soft prompt appears, "Consider stopping and starting a new note — short notes transcribe faster and file cleaner." Recording continues; this is a nudge, not a limit. A hard safety stop at 30 minutes protects storage and transcription chunking, saving the audio and starting a continuation note if the user taps Record again.

#### Anchored notes — attaching a note to a specific span

A note — voice or typed — can be anchored to **exactly one span** of the item's document: a sentence, a paragraph, or a bullet. Item-level notes (the default flow above) remain available and unchanged; anchoring is an additional, more precise attachment, not a replacement.

**Interaction — double-tap to select the span.**

1. In the Item Reader, the user **double-taps on text**. The app selects the **containing sentence** by default.
2. The selection shows drag handles so the user can adjust it manually, plus a quick toggle — **Expand to paragraph / bullet** — that grows the selection to the whole containing block in one tap (and back to sentence).
3. A small action bar appears above the selection with exactly three actions: **Record voice note**, **Type note**, **Cancel**. Nothing records or opens until the user picks one.
4. **Zoom conflict, resolved explicitly:** in this reader, double-tap **on text** means anchor selection, never zoom. Zoom is pinch only, plus double-tap on **non-text margins** (page edges, gaps between blocks) which still toggles zoom. There is no double-tap-zoom on text.

**Anchor data model — anchors must be stable.**

Anchors are recorded against the PC-supplied text extract (section 8.3), not against pixels. The extract ships with deterministic block IDs (one per paragraph/bullet, page-numbered), so a text anchor records all of:

- `item_id`
- `page`
- `block_id` — the containing block from the extract
- `sentence_index` — the sentence's index within the block, where the span is a single sentence (null when the span is a whole block)
- `char_start` / `char_end` — character offsets of the span within the block's extract text
- `anchor_quote` — **the verbatim text of the anchored span, stored in the note's `meta.json`** (section 8.5). This is mandatory, not redundant: it keeps the note locatable and meaningful even if rendering or pagination differs between the tablet renderer and the PC, and it is what the PC side displays against the return.

**Region fallback.** If the item's document has no usable text layer (the extract carries `[[no-text-layer]]`, section 8.3) — a scanned PDF, an image-only page — text anchoring is impossible and the anchor degrades to **page + region**: the user draws or taps a bounding box on the page, and `meta.json` records the anchor with `type: "region"`, the page, and normalised region coordinates `{x, y, w, h}`. No `block_id`, offsets, or quote exist in this mode, and the app says so plainly when offering it ("No text layer — this note will be pinned to a page region").

**Creating the note — the anchor is fixed at capture start.**

- **Record voice note** reuses the attached-recording UX above exactly: immediate start, slim bar with timer/waveform/Pause/Stop, page markers still recorded if the user turns a page while recording. The **anchor is fixed at record start** — page turns during recording add page markers, they never move the anchor.
- **Type note** opens a simple text editor (stylus handwriting-to-text is not required; pen ink is not a typed note). On save, the typed text is the note's body: it returns as `note.md` and `meta.json` marks it `note_type: "text"` — clearly distinct from a transcribed voice note (`note_type: "voice"`, body `transcript.md`) everywhere the note appears, on the tablet and on the PC (section 8.5).
- On stop/save, the note appears inline under the item like any other note, **and** at its anchor in the document (below).

**Reader UX — anchored notes are visible in the document.**

- An anchored span is visibly marked in the reader: a **subtle highlight** over the span plus a **margin marker**. When several notes share one span, the marker shows their **count** (one marker, never stacked duplicates).
- Tapping a margin marker lists the notes anchored there (first transcript line or typed-text opening, time, voice/text label); tapping one in the list opens it, and a voice note can be played from there.
- **Re-anchoring and detaching:** from a note's menu, **Move anchor** re-enters the double-tap selection flow and replaces the anchor object (quote and all fields recomputed from the new span); **Detach to item** removes the anchor (`anchor: null`) and the note becomes an ordinary item-level note. Deleting the note deletes its anchor with it — no orphan markers may survive a deleted note.
- Highlights and markers are part of the reader's overlay state, restored on re-entry like page position, and must survive packet re-import of the same `packet_id` as long as block IDs are unchanged (they are deterministic, section 8.3).

### 6.5 Item tabs — Document, My Notes, Actions


Each item has three tabs, reachable from the reader and from the Today card:

- **Document:** the PDF, its bookmarks, and the annotated-page count.
- **My Notes:** handwritten note pages for this item plus every note for this item. **Anchored notes are listed first, in document order** (by page, then block, then position within the block), each entry showing its **anchor quote** above the note's first line, so the list reads as a walk through the document. Item-level (unanchored) notes follow in their own group, in chronological order, each with its page markers. This tab is the complete record of the user's thinking on this item, and it is what the next packet's notes-from-last-block item reproduces on the PC side — anchor quotes included, so a returned note is never separated from the span it was about.
- **Actions:** checkboxes and decision lines created **only** by the trigger-phrase rule in section 7.2. The user can check a box, edit a line, or delete a line. He can also add a line manually by typing or dictating with a trigger phrase. Nothing else creates entries here.

### 6.6 Done flow — closing an item

1. Tap **Done** in the top bar.
2. The app requires a short closing voice note before it will mark the item complete. Prompt text, exactly: **"Decision in one sentence."**
3. The user records (about 10 seconds), sees the transcript once the transcription queue completes it, and confirms or re-records.
4. The item status becomes Decided, the closing transcript is stored as the item's decision line, and the Today card collapses to a single line: order, title, "DECIDED", and the time.
5. **Park** is the alternative close: it requires no voice note, sets status Parked, and carries the item into the next packet's manifest as a carried-over item if the PC build includes it. Parked is a legitimate outcome, not a failure state.

### 6.7 Screen 3 — Meeting Mode

Entered from a Schedule card.

**Teams is the meeting client.** The user joins and attends the actual meeting in **Microsoft Teams (work account)** on the tablet — Teams is a first-class allowed app, never suspended, network-allowed in both modes (section 5, Appendix A). Packet's Meeting Mode sits alongside Teams; it does not join, host, replace, or embed the meeting. What Packet provides around the Teams meeting is: the agenda and talking points from the packet, Star marks, stylus notes, and the post-meeting solo debrief (below).

- **Join flow:** a Teams meeting reminder / starting alert — the one Outlook/Teams notification class allowed in Work Mode (section 5.4) — or the Schedule card prompts the user; he opens Teams and joins from there. After the meeting ends, he returns to Packet Meeting Mode for the debrief. Packet never auto-opens Teams and never joins anything by itself.
- Layout: the meeting's agenda and talking points from the packet on the left (or top), a **giant Record button** on the right (or bottom), and a large **Star** button beside it. The Record and Star controls belong to Packet's own capture (debrief and in-Packet notes), not to the Teams meeting itself.
- Tapping Star during a recording inserts a timestamp marker. In the transcript, starred moments are flagged so the user can find the moment without re-listening. The app does not interpret why he starred it.
- Stylus note area is available alongside, saved as a handwritten page attached to the meeting item.
- **Recommended default pattern, stated in the UI:** record a solo debrief immediately after the meeting instead of recording the meeting itself. Meeting Mode's first-run helper text says this in one sentence.
- **Consent warning:** the first time Record is tapped in Meeting Mode on each day, show: "Recording other people may require their consent and may be restricted by company policy. The post-meeting debrief avoids both issues." Buttons: Record debrief later, Continue. Never block the debrief path with this warning.
- Meeting recordings, if made, stay on the tablet like all audio (section 2.6); what returns is their transcript, in a return package like any other note's, with `type` set from the meeting item. They are transcribed on the tablet, segment by segment, by the same on-device engine (section 10). Long recordings use the segmented queue in section 10.3.

### 6.8 Quick Note and Triage

- **Quick Note:** from Home, + Quick Note starts a voice capture with no item attached. It is stamped only with time. On stop, it gets the same on-device transcription and inline display as attached notes.
- Unattached notes are counted on the Home screen and in Triage. They are returnable, but they are not finished until triaged.
- **Triage screen:** shown on demand and offered once at end of day if unattached notes remain. Each unattached note is a card with playback, transcript, and two actions: **Attach to item** (a simple list of today's items; tap one) and **Delete**. Drag-to-attach is the preferred interaction where the framework supports it reliably; the tap-to-attach list is the required fallback and must always exist. A note can also be left unattached deliberately, marked "General", which files it under the day rather than an item.
- Nothing floats forever: untriaged notes older than the current day appear at the top of Triage with their original date until they are attached, marked General, or deleted.

### 6.9 Screen 4 — Outbox

- Lists every return package for the current packet: note packages (text only — transcripts and typed notes, never audio, section 2.6), annotated PDFs, item state, and the day state file.
- Header summary in plain counts, for example: "4 voice note transcripts, 1 typed note, 11 annotated pages, 2 actions — Ready."
- Each package row: name, type, size, created time, and status: Ready, Sent, or Confirmed. Confirmed is set only when the package is seen by the PC side in a later packet's manifest acknowledgement, or when the user marks it manually after verifying a return on the PC. Do not fake confirmation from a share-sheet tap alone.
- **SYNC RETURN** button: prepares all Ready packages in `Outbox/` and instructs the user, in one line, which transport to complete: "Sync Return via OneDrive (SAF) — keep Wi-Fi on until Packet confirms the export." For the email path, it opens the package list with Share via Outlook per package.
- After a return, packages move to a Sent state but are **not deleted from the tablet** until the next packet import confirms ingest or the user purges the archive manually. This is the recovery path if a transfer silently fails.

### 6.10 Edge cases — required behaviours

| Case | Required behaviour |
| --- | --- |
| Duplicate packet import | Detect by `packet_id`. If identical (manifest checksum match), report "Already imported" and change nothing. If the same `packet_id` arrives with different content, import as a revision, keep both, and flag it on Home. Never silently overwrite state or annotations. |
| Partial or corrupted packet | If a file fails its checksum or a PDF will not open, import the valid items, list the failed item on Home as "Failed to import — re-sync this item", and log the failure. One bad file must never block the whole packet. |
| Sync conflict on return | Returns are new directories with unique `note_id`s; they never overwrite PC files. If the PC already holds a package with the same `note_id`, ingest treats it as a duplicate (section 9.3). |
| Recording on low battery | Below 15% battery, warn before starting a recording. Below 5%, refuse to start a new recording and prompt to finish and return what exists. An in-progress recording must be saved safely if the device shuts down — write audio incrementally, not only on Stop. |
| Low storage | Below 500 MB free, block new packet import with a plain explanation and offer archive purge. Below 200 MB free, block recording start. Never delete user audio or annotations to make space automatically. |
| Recording interrupted (call, crash, app killed) | On next launch, recover any orphaned audio file into the tablet-local store, create its note record with status "recovered", and surface it in Triage. |
| Airplane mode left off after sync | Persistent banner after five minutes online post-sync (section 5.5). The app never turns radios on or off itself. |
| Clock and timezone | All timestamps are local time with offset stored in metadata. A timezone change mid-day must not reorder notes; sort by stored sequence number within the day, display by local time. |
| Very long item (100+ pages) | Reader must lazy-render pages. Search and page jump must stay responsive. Annotation layers load per page, not for the whole document. |

### 6.11 Offline full-text search within the packet

- Search box on Home searches the current day's packets only.
- Index source: the PC-supplied text extracts shipped with the manifest (section 8.3), plus the user's own transcripts (machine transcript and user-edited version where present) and action lines. Build a simple local inverted index or SQLite FTS table at import time. No network, no embeddings, no semantic search in v1.
- Results list: item title, page number, and a short surrounding text snippet from the extract — the extract's own words, never a generated summary. Tapping a result opens the item at that page.
- Search must make clear which corpus matched: document text or "your notes".

## 7. Cognition guardrails: AI is a clerk, not a thinker

This section is a product requirement, enforced in acceptance testing (section 15). It is not guidance.

### 7.1 What the system is allowed to do

- Transcribe speech to text, verbatim, on the tablet only.
- Format: punctuation, paragraph breaks, timestamps, page links.
- File: place a note under its item, name files, build packets from sources the user selected.
- Extract: copy sentences the user explicitly tagged with a trigger phrase (section 7.2).
- Compile on the PC side: assemble the documents the user selected, in the order he selected, into a packet.

### 7.2 Trigger-phrase rule — the only extraction allowed

A sentence is copied to an item's Actions tab **only** when the user says one of these literal trigger phrases at the start of the sentence:

- "Action item:" — creates an unchecked checkbox entry.
- "Decision:" — creates a decision log entry.
- "Question:" — creates an open-question entry.

Matching is literal and case-insensitive, applied to the transcript. No fuzzy matching, no intent detection, no inference that a sentence "sounds like" an action. If the user did not say the trigger, the sentence stays in the transcript and nowhere else. The trigger list is fixed in v1 and is shown in the app under a single "How capture works" info page, so the user always knows the exact contract.

### 7.3 Prohibited features — out of scope, do not build

- Automatic summaries of documents, notes, meetings, or the day — at any tier, on any device.
- Drafting: replies, documents, messages, or talking points written by a model.
- Recommendations, prioritisation, ranking, or "suggested next steps".
- Automatic action-item, decision, or topic extraction beyond section 7.2.
- Sentiment, importance, or urgency scoring of any content.
- A chat interface to the packet, or question-answering over the user's work.
- Auto-generated titles or labels that replace the user's or the source's own titles. (A timestamp and item name is a label; a model's paraphrase is not.)
- Any LLM call in the tablet app in v1. The tablet's only model is the speech recogniser.
- Any cloud transcription, and any PC-side transcription or re-transcription. Transcription is tablet-only (section 10).
- Any option, toggle, setting, or per-note choice to include audio in a return package, return a note "as audio", or send a voice file off the tablet by any transport. This is prohibited as a *feature*, not merely defaulted off (section 2.6).

A pull request or build that adds any of the above fails review against this spec, regardless of quality or opt-in toggles.

