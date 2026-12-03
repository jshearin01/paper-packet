## 8. Data formats and folder contracts

All contracts are files, not APIs. Any component that honours these contracts interoperates with the others. JSON files are UTF-8, pretty-printed, and use ISO 8601 timestamps with timezone offset.

### 8.1 PC folder structure

Inside the already-syncing OneDrive folder. The scripts create this structure; the user never manages it by hand except during the manual OneDrive-app fallback (section 4.1).

```text
OneDrive\<Company>\TabletPacket\
  Out\                          <- packet_build writes here (PC -> tablet)
    2026-10-21_p1\
      manifest.json
      packet.pdf
      items\
        example-eco.pdf
        example-doc.pdf
      text\
        example-eco.txt
        example-doc.txt
  In\                           <- returns land here (tablet -> PC)
    2026-10-21_0942_example-doc\   (one folder per note, section 8.5)
    2026-10-21_1015_example-doc\
    _annotated\                 <- flattened annotated PDFs from the app
    _state\                     <- item_state.json, day_state.json
  Archive\
    Sent\                       <- packets after their day is complete
    Filed\                      <- return packages after filing (content unchanged)
  Logs\
    build-log.txt
    ingest-log.txt
```

The Outlook rule or Power Automate flow for Adapter 3 saves `[TABLET RETURN]` attachments into `In\` so `packet_receive` sees one return location regardless of transport.

### 8.2 Tablet folder structure

Root is the user-chosen `TabletPacket/` directory (internal storage or microSD).

```text
TabletPacket/
  Inbox/                        <- transports drop new packets here
    2026-10-21_p1/  (same internal layout as PC Out)
  Working/
    2026-10-21_p1/
      items/                    <- working copies; annotation attaches here
      annotations/              <- per-item annotation layer JSON + overlays
      audio-tmp/                <- in-progress recordings (crash recovery)
  Outbox/                       <- return packages, ready to transport (TEXT ONLY — no audio ever, section 2.6)
  LocalAudio/                   <- voice recordings; tablet-local only, never copied to Outbox/ or off the device
  Archive/
    Packets/                    <- imported packets after the day closes
    SentReturns/                <- returns kept until PC confirmation
  app.db                        <- SQLite metadata and state
```

### 8.3 manifest.json

One manifest per packet. Written by `packet_build`, read by the app at import. The manifest also carries checksums so partial copies are detectable.

```json
{
  "packet_id": "2026-10-21_p1",
  "date": "2026-10-21",
  "packet_index": 1,
  "packets_planned": 3,
  "generated_at": "2026-10-21T08:28:00-04:00",
  "generated_by": "packet_build 1.0",
  "bundle": {
    "file": "packet_bundle.zip",
    "sha256": "<hex checksum of packet_bundle.zip>",
    "bytes": 12345678
  },
  "schedule": [
    {
      "event_id": "cal-001",
      "title": "Example Doc: Pricing review",
      "start": "2026-10-21T11:00:00-04:00",
      "end": "2026-10-21T11:30:00-04:00",
      "location": "Video call",
      "item_id": "mtg-pricing-review",
      "agenda_file": null
    }
  ],
  "items": [
    {
      "item_id": "notes-last-block",
      "order": 0,
      "title": "Your notes from last block",
      "type": "note",
      "source": "Packet return",
      "file": "items/notes-last-block.pdf",
      "pages": 4,
      "text_extract_file": "text/notes-last-block.txt",
      "sha256": "<hex checksum of file>",
      "carried_over": false
    },
    {
      "item_id": "example-doc",
      "order": 1,
      "title": "Example Doc: Onboarding Revamp",
      "type": "prd",
      "source": "SharePoint",
      "file": "items/example-doc.pdf",
      "pages": 14,
      "text_extract_file": "text/example-doc.txt",
      "sha256": "<hex checksum of file>",
      "carried_over": false
    }
  ]
}
```

Rules:

- `item_id` is a stable slug, unique within the day, reused across packets when the same work item recurs, so notes accumulate against one identity.
- `type` is one of: `prd`, `ticket`, `email`, `meeting`, `data`, `note`.
- `order` defines Today list order. The app never reorders by type, recency, or any inferred importance.
- **Notes-from-last-block convention:** the first item (`order: 0`) of every packet after the day's first is the user's own returned notes from the previous block — verbatim transcripts (the user-edited version where it exists, otherwise the tablet-produced `transcript.md`), his decision lines, and his action checkboxes, compiled into a readable PDF plus text extract. If there were no returns, this item is omitted rather than padded.
- Every `file` and `text_extract_file` path is relative to the packet folder. Text extracts are plain UTF-8 text with a page-break marker line `--- page N ---` so search results can report page numbers.
- **Block-ID contract (required for anchored notes, section 6.4):** `packet_build` MUST emit the text extract with a stable, deterministic block ID for every paragraph and every bullet, in the form of a marker line `[[block:<block_id>]]` immediately before the block's text, where `<block_id>` is `p<page>-b<nnn>` (page number plus the block's sequential index on that page, assigned in extraction order — the same source document always yields the same IDs). Page markers and block IDs together are what text anchors record against. If a source document has no usable text layer, the extract states that plainly (`[[no-text-layer]]`) and anchoring for that item degrades to region mode (section 6.4).
- **Pre-rendered page images (L1):** for every item, `packet_build` also writes `pages/<item_id>/p<nnn>.webp` (or `.jpg` where WebP rendering is unavailable), each image fitting **inside 1920×1200 at its native aspect ratio, letterboxed, never stretched or cropped**, compressed for matte-screen legibility. The manifest gains a `page_images` field per item listing the image directory and count. The reader prefers these images (section 6.3); the PDF remains the annotation/print source of truth.
- **Packet size and page caps — counting rules (L1, L2; v1.6):** a single packet is capped at **100 pages and 50 MB total**. The **page cap counts all delivered pages, including item 0** — no cover/separator pages exist in this design, so nothing sits outside the count. The **size cap counts the entire packet folder**, including page images, text extracts and `manifest.json`. `packet_build` must refuse to silently exceed either cap.
- **Splitting (v1.6):** when a cap forces a split, split at **item boundaries, in the confirmed order**, first. An item is divided at a page boundary only when **that item alone exceeds a cap**; a divided item is recorded in the manifest with a split object (for example `"split": {"part": 1, "parts": 2, "continues_in_next_packet": true}`), the first part goes in this packet, and the remainder is queued for the next packet — so sync time and first-render time stay predictable on slow Wi-Fi and a weak GPU.
- `packet.pdf` is exactly the item PDFs concatenated in the confirmed order — no cover sheet, item separators, blank or ruled pages, or any other added pages. The app works from the individual item files; `packet.pdf` exists for the paper fallback and for whole-packet reading, and its page count equals the sum of the item PDFs' pages, which is what the page cap above counts.
- **Packet bundle — `packet_bundle.zip` (v1.8, required for SAF import, section 4.1):** `packet_build` also emits a single `packet_bundle.zip` **inside each packet folder**, containing the packet's files (manifest, item PDFs, text extracts, page images, `packet.pdf`). The manifest records it in a top-level `bundle` object: `"bundle": {"file": "packet_bundle.zip", "sha256": "<hex>", "bytes": <n>}`. The bundle itself is not listed inside itself. Packet's SAF import pulls only this bundle (plus the manifest read for verification), checks the bundle's sha256 + byte count against the manifest values, unzips locally, then verifies the extracted files against their per-file manifest checksums. A bundle whose sha256 or size does not match is rejected whole — never partially imported. The bundle's bytes count toward the packet folder for the size cap above (the folder total is what syncs through OneDrive in any case).

### 8.4 Packet PDF conventions

- **Concatenation rule — no added pages:** `packet.pdf` is exactly the item PDFs concatenated in the user's confirmed order. No cover sheet, no item separators, and no blank or ruled pages are generated anywhere in the packet system — nothing is added before, between, or after the items. `packet.pdf` exists for the paper fallback and for whole-packet reading; the app works from the individual item files. Its page count equals the sum of the item PDFs' pages, which is what the page cap in section 8.3 counts.
- Fonts embedded, pages numbered within the packet, no hyperlinks relied upon (they are inert on paper and offline by design).
- **Matte-legibility template rule (L4; v1.6 scope):** minimum body font size **11 pt** in generated packet PDFs, headings proportionally larger, and all PDF rendering / page-image export at **200 DPI or higher**. This offsets the matte layer's text-clarity loss (section 2.7, L4). The minimum-font rule binds **only PC-generated documents**. **Existing PDFs are reproduced faithfully regardless of their font sizes** — a small-font source is included as-is, the exception is **logged, not escalated** to the user, and the rule never justifies re-rendering, enlarging, or substituting a summary for a source. Page images follow section 8.3: fit inside 1920×1200 at native aspect, letterboxed, never stretched or cropped.

### 8.5 Return package — one folder per note

Directory name: `YYYY-MM-DD_HHMM_item-slug`, with a numeric suffix if two notes share a minute and item.

```text
2026-10-21_0942_example-doc/
  transcript.md               (voice notes: the single transcript, produced on the tablet)
  transcript_user_edited.md   (present only if the user edited; this is the final version)
  note.md                     (typed notes only, instead of transcript.md: the user's typed text)
  meta.json
  (NO audio file — in any format, under any name. Section 2.6.)
```

`meta.json`:

```json
{
  "note_id": "n-20261021-0942-01",
  "packet_id": "2026-10-21_p1",
  "item_id": "example-doc",
  "kind": "voice_note",
  "note_type": "voice",
  "anchor": {
    "type": "text",
    "page": 7,
    "block_id": "p7-b004",
    "sentence_index": 1,
    "char_start": 212,
    "char_end": 289,
    "anchor_quote": "Rollout begins in the first week of December for all regions."
  },
  "created_at": "2026-10-21T09:42:00-04:00",
  "duration_sec": 48,
  "start_page": 7,
  "page_markers": [
    { "t_sec": 0, "page": 7 },
    { "t_sec": 31, "page": 8 }
  ],
  "star_markers_sec": [],
  "triggers": [
    { "type": "action", "text": "ask Priya for the actual freeze calendar before I approve this" }
  ],
  "status": "ready",
  "engine": "sherpa-onnx-parakeet-tdt-0.6b-v3-int8",
  "transcription_status": "done",
  "supersedes_note_id": null
}
```

Rules:

- `kind` is one of: `voice_note`, `closing_decision`, `meeting_recording`, `meeting_debrief`, `quick_note`.
- `note_type` is one of: `voice` (body is `transcript.md`, produced on the tablet) or `text` (body is `note.md`, typed by the user; no transcription is involved and `transcription_status` is `not_applicable`).
- `anchor` is the object defined in section 6.4 (Anchored notes): `{type: "text" | "region", page, block_id, sentence_index, char_start, char_end, anchor_quote}` for a text anchor; `{type: "region", page, region: {x, y, w, h}}` (normalised page coordinates) for a region anchor; and `null` for an item-level note with no anchor. Anchored notes are still text-only returns — the anchor travels in `meta.json`, never with an audio file.
- `meta.json` contains **no** audio filename, audio checksum, audio-size, or audio-included field, because a return package never contains audio (section 2.6). `duration_sec` is retained as note metadata only.
- `status` on the tablet is one of: `ready`, `sent`, `confirmed`, `recovered`, `superseded`.
- Transcript files are Markdown with a fixed header (see section 10.5). There is exactly one machine transcript per voice note. The body is the transcript text and nothing else — no generated title, no summary block.
- Handwritten pages and annotated PDFs return alongside note packages in `Outbox/` under `_annotated/` and are listed in the day state file rather than inside a note package.
- **Completeness (v1.6):** a return package is **complete only when `meta.json` is present and every file it lists is present with stable size** (unchanged across the ingest check — a file still growing is a package still syncing, not a finished return). An **incomplete** package contributes **only its IDs and missing-file status** to the next packet's item 0 — **never partial text**: no transcript fragment, note fragment, or trigger line from an incomplete package is presented, filed as content, or proposed as a candidate task (section 9.3).

### 8.6 Item state and day state files

`item_state.json` (one per packet, in Outbox `_state/` at return time):

```json
{
  "packet_id": "2026-10-21_p1",
  "items": [
    {
      "item_id": "example-doc",
      "status": "decided",
      "last_page": 14,
      "decided_at": "2026-10-21T10:15:00-04:00",
      "decision_note_id": "n-20261021-1014-01",
      "note_ids": ["n-20261021-0942-01"],
      "handwritten_pages": 2,
      "bookmarks": [3, 9]
    }
  ]
}
```

`day_state.json`: date, packets imported, packets returned, counts of notes by kind, untriaged count, and the app version. The PC ingest uses these files to file returns and to build the next manifest's carried-over and notes items. State files are data about the work, never a behavioural report — there is no streak, score, or productivity metric anywhere in either file.
- **Flat-battery guarantee (L10):** item state, page position, note metadata, and queue state are written to disk **as they change**, not only at clean exit or end of day. If the battery dies mid-block, the next launch restores the last written state and loses nothing except an in-progress recording segment, which is recovered by the section 6.10 interruption rule. AT-34 tests this by letting the device die.

## 9. PC companion — packet building and receiving only

**The work PC has exactly two jobs: build the packet, and receive what the tablet returns — file it, present it verbatim, and carry out only the follow-through tasks the user confirms.** Both jobs are confirmation-gated (v1.5): no packet is built on an assumed scope (section 9.2), and no task drawn from a return is executed without the user's confirmation (section 9.3). It does not transcribe. It does not re-transcribe. It does not improve, clean up, or replace any transcript. The transcript that arrives from the tablet — with the user's edits where he made them — is the final transcript.

**Scope (v1.7):** This section — and the work-PC prompt that implements it — applies only to packet creation and packet intake: it is a scoped mode the user explicitly invokes with a packet build or return-intake request, not a general operating mode for the PC agent's other work, workflows, or tasks.

### 9.1 Runtime constraints

- Windows, no installs. Implementation language: PowerShell for orchestration and file handling; Python only where it already exists in the environment through the user's existing Codex or Claude Code tooling, for PDF assembly and text extraction from source documents. If Python is absent, the build must still work with PowerShell and .NET built-ins for file and manifest operations, degrading only PDF assembly to a documented manual step.
- Both scripts are invoked **manually** by the user inside a batch window. No scheduled tasks, no watchers, no background services in v1.
- Both scripts log every file written or moved, with timestamps, to `Logs/`. A run that cannot complete must say what it did and did not do, in the log and on the console.
- Neither script may contain, import, or invoke any speech-recognition code or model. This is checked in acceptance testing (AT-16) by inspecting the scripts, not just their behaviour.

### 9.2 packet_build

**Inputs (chosen by the user, every run):** the calendar events to include, the documents, tickets, email threads, and data files for this block. The script never selects content on its own.

**Confirmation gate — before any generation (v1.5, mandatory):** `packet_build` never runs on an assumed scope. Before generating any packet, the PC agent (or the user driving the script) must:

1. Ask the user clarifying questions sufficient to pin the scope down: which items and sources, which packet number and date, which calendar events, and anything ambiguous about sources named loosely.
2. Present the proposed item list and scope back to the user for confirmation, in order, including the notes-from-last-block item where one applies and any expected page/size split.
3. Build only on the user's **explicit confirmation** of that item list and scope. A vague instruction ("build today's packet"), a previous day's pattern, or an obvious-looking source set is not confirmation. If the user corrects the list, present the corrected scope and confirm again.

**Steps (after confirmation):**

1. Read `In\_state\day_state.json` and any newly filed returns (section 9.3) to assemble the notes-from-last-block item: the tablet-produced transcripts in chronological order (user-edited version where it exists, otherwise `transcript.md`), decision lines, and action checkboxes, rendered as a PDF plus text extract. The script copies this text verbatim — it does not re-derive it from audio.
2. Convert each selected source to PDF where needed, preserving the source's own title. Record source labels exactly as supplied.
3. Extract plain text per item with page markers; write to `text/`.
4. Assemble `packet.pdf` per section 8.4: concatenate the item PDFs in the user's confirmed order, adding nothing — no cover sheet, item separators, blank or ruled pages.
5. Write `manifest.json` with checksums; increment `packet_index` for the day.
6. Write the packet folder into OneDrive `TabletPacket\Out\` — including `packet_bundle.zip` with its sha256 + bytes recorded in `manifest.json` (section 8.3) — and log the run: packet ID, item count, page count, generation time.
7. Print a short console summary for the batch ritual: what is in the packet, in order, and confirmation that the notes item is first.

**Hard rule for any LLM involved in building:** compile and format **only**. The model or script may convert formats, order pages, concatenate the item PDFs into `packet.pdf`, and extract text from source documents. It must not summarise a source, add recommendations, draft any part of a document, re-title a source in its own words, omit content it judges unimportant, or transcribe any audio. If a source cannot be converted faithfully, include it as-is and note the conversion failure in the log — never substitute a summary for the document.

### 9.3 packet_receive — filing, verbatim presentation, and confirmed follow-through; never transcription

`packet_receive` replaces any earlier notion of a transcription-performing ingest step. Its first job is still custody, not processing — but (v1.5) its job no longer ends at filing plus verbatim presentation. After a return is filed and presented, the PC agent helps the user act on it, under the confirmation rules in steps 7–11 below. Nothing in those steps authorises interpretation: candidate tasks are grounded only in the user's own verbatim trigger lines, and execution is only ever of tasks the user confirms.

**Steps:**

1. Scan OneDrive `TabletPacket\In\` (including anything the Outlook rule saved there). There is no USB staging folder — Adapter 2 is DLP-blocked (section 4.2).
2. Duplicate detection: a package whose `note_id` already exists under `Archive\Filed\` is skipped and logged as a duplicate. Never file the same note twice.
3. Verify each new package is complete and conforming: `meta.json` present, and the note body present — `transcript.md` for a voice note (or `transcription_status` in `meta.json` explains why not) or `note.md` for a typed note. **Conformance check:** a valid return package contains no audio file in any format (`.m4a`, `.aac`, `.wav`, `.mp3`, `.opus`, or any other). If an audio file is found in a package, the package is non-conforming: log it, do not file the audio, and flag it to the user — audio is never expected, accepted, or filed on the PC (section 2.6). Incomplete packages are logged and left in place for the user to decide about; they are never "fixed" by transcribing them on the PC. **Completeness (v1.6, section 8.5):** a package counts as complete only when `meta.json` is present **and every file it lists is present with stable size**; an incomplete package contributes **only its IDs and missing-file status** to item 0 — never partial text.
4. File the package **unchanged**: copy `transcript.md` (or `note.md` for a typed note), `transcript_user_edited.md` where present, and metadata into the user's work folders using a predictable convention — by date, then by item — and move the package to `Archive\Filed\`.
5. File annotated PDFs and state files; update the day's working notes file that the next `packet_build` reads for the notes-from-last-block item, using the filed transcripts exactly as received.
6. Log the run: packages filed, duplicates skipped, incomplete packages, and failures. The log must not contain a transcription time or engine field, because no transcription happened.
7. **Present the return verbatim.** Show the user the filed transcripts exactly as received (user-edited version where present), with anchored notes under their anchor quotes, and extract only the literal trigger lines (`action item:`, `decision:`, `question:` — matched exactly, no inference). Presentation changes nothing and acts on nothing.
8. **Propose candidate PC-side tasks — narrowed (v1.6).** Candidates come from **only** two sources: (a) literal **`action item:` lines**; and (b) **`decision:` lines whose post-colon text is an imperative instruction — it begins with a verb** (a `decision:` line that merely records an outcome grounds no candidate). `question:` lines are presented (step 7) but ground **no** candidate on their own. **Anchored notes** are candidates **only if their own text contains a literal trigger** under (a) or (b) — being anchored, starred, or emphatic is not a trigger. Each proposal quotes its trigger line verbatim and names its scope, `action item:` proposals first. No proposal may be grounded in the agent's own reading of what a note "implies".
9. **Ask, then execute only what is confirmed.** Ask the user which proposed tasks to perform, and execute only the confirmed ones, inside the current batch window. Report each executed task's result individually — done, failed, or blocked, and what changed where. An unconfirmed proposal is never executed, in this batch or a later one, without a fresh confirmation.
10. **Carry unconfirmed proposals and unresolved items forward, labelled, across days (v1.6).** Any proposal the user does not confirm, and any other unresolved item, carries forward — **across days, not just to the next packet** — into the **next morning's first packet item 0**, in a separate section labelled **"Unconfirmed proposals — not yet confirmed"**, each entry with its verbatim trigger line and **labelled with its origin date**. Carrying ends only when the user resolves the entry: **"done"** (completed / no longer needed as a proposal) or **"dismiss" / "drop"** (discarded) — **dismissals are logged**. The label is part of the rule: item 0 must never present an unconfirmed proposal as an agreed action, and an entry the user has not resolved is never silently dropped.
11. **Outward-facing acts need a second, separate yes.** Sending or submitting anything — an email, a message, a form, a filing in an external system, anything another person will see or rely on — requires a separate explicit yes from the user on the **exact final content** (and destination) before it is sent. Confirming the task ("yes, send Priya the dates") is not that yes; the agent shows the exact final content, and only the user's yes on that content authorises the send.

### 9.4 Example daily runbook

```text
08:30  Batch 1 (PC, ~20 min)
  - On a blank page, write top 3 from memory. Then open PC.
  - Run packet_receive (nothing to file on day 1; on later days, yesterday's late returns).
    If returns were presented: proposals are made from their trigger lines, and only
    tasks the user confirms are executed (section 9.3 steps 7-11).
  - Confirm the item list and scope for Packet 1 with the PC agent (clarifying
    questions first — section 9.2 gate), then run packet_build.
  - Sync tablet: Packet Sync via SAF — pull `packet_bundle.zip` from OneDrive, verify, unzip (section 4.1).
  - Tablet shows "Packet 1: 6 items, 42 pages." Airplane mode ON. Laptop closed.

12:30  Batch 2 (PC, ~15 min)
  - Tablet: confirm transcription queue is empty, then SYNC RETURN
    (Packet exports returns into `TabletPacket/In` via SAF, byte-count verified). Returns already contain finished transcripts.
  - Run packet_receive -> transcripts and typed notes filed unchanged (text only; no audio ever arrives, section 2.6).
    Returns are presented verbatim; candidate tasks are proposed from the trigger
    lines (action items first) and only confirmed tasks are executed and reported.
    Unconfirmed proposals go into Packet 2's item 0 labelled as unconfirmed.
  - Confirm sources for Packet 2 (Packet 1 notes are item 0 automatically).
  - Run packet_build. Sync tablet. Airplane mode ON. Laptop closed.

16:30  Batch 3 (PC, ~20-30 min)
  - Tablet: SYNC RETURN. Run packet_receive, present returns, confirm/execute
    proposed tasks as in Batch 2 (outward sends need their own yes on the exact
    final content — section 9.3 step 11).
  - Type final decisions (written by hand / dictated and transcribed on the tablet
    earlier) into work systems yourself.
  - Optionally confirm scope and build an evening Packet 3, or leave returns for tomorrow's Packet 1.
```

## 10. Transcription — tablet-only, on-device, offline

**All transcription happens on the TCL tablet, on-device, offline. There is no PC transcription tier and no cloud transcription tier.** Work audio never leaves the tablet at all — not for processing, and not in a return package. What returns to the PC is the finished transcript text only (section 2.6).

There is **one transcript per note**. It is produced on the tablet. If the user edits it, his edited version is the final version. No second pass, on any machine, ever replaces it.

### 10.1 Primary engine — Parakeet TDT 0.6B v3 via sherpa-onnx

- **Model:** NVIDIA Parakeet TDT 0.6B v3 (`parakeet-tdt-0.6b-v3`).
- **Runtime:** sherpa-onnx on Android, using the ONNX build, int8-quantized where an int8 build is available. Integrated through the sherpa-onnx Flutter package so the recogniser lives in the same codebase as recording and the queue.
- **Language:** English. The model is loaded once and kept resident during a transcription job; it is not reloaded per segment.
- **Configuration:** the engine is selected by a single flag in the app's local config, set at setup and during the fallback procedure in section 10.6:

```text
TRANSCRIBER=parakeet | whisper-small | moonshine | zipformer-small
```

Default: `parakeet`. No other code branches on this value beyond loading the selected model.

### 10.2 Why not Bark 3.0 — noted briefly, not used

ConwayResearch Underdog Bark 3.0 was considered earlier in the design. It is **not used**: it has no Android runtime (its supported runtimes are Python/PyTorch and MLX on Apple silicon), and this system transcribes only on the tablet. Parakeet TDT 0.6B v3 — the base architecture Bark 3.0 is built on — has the sherpa-onnx/ONNX support the tablet needs, so the design standardises on Parakeet directly. Do not design, stub, or prototype any Bark integration against this spec.

### 10.3 Performance as a first-class design constraint (Helio G80)

The Helio G80 is the weakest link in the system. The following are requirements, not optimisations:

**Chunking by design.**

- The UI encourages notes of 30 seconds to 3 minutes (section 6.4), which is also the transcription sweet spot on this processor.
- Any recording longer than 3 minutes is **automatically split into segments of at most 3 minutes** at stop time (splitting on silence near the boundary where detectable, otherwise a hard cut). Segments are transcribed one at a time, in order, and the transcript is assembled in segment order with segment boundaries marked in the working view but not in the exported `transcript.md` body.
- Meeting Mode debriefs and any meeting recordings are the expected long-form case and always go through segmented transcription. There is no separate long-form engine.

**Background queue with visible progress.**

- Transcription runs as an Android foreground service / background job with a persistent low-key notification while active, so the user can keep reading, annotating, or recording the next note while transcription proceeds.
- Every note carries a transcription state, shown wherever the note appears: **Queued**, **Transcribing** (with segment progress, for example "segment 2 of 4"), or **Done**. A failed segment is marked Failed with a Retry button; other segments and other notes continue.
- The queue is **single-threaded**: one segment transcribes at a time. It **yields to recording and reading** — starting a recording or actively turning pages pauses segment starts (an in-flight segment may finish), because the G80 cannot do both well (section 2.7, L1). It **pauses on low battery**: below 20% no new segment starts (the existing section 10.3 battery rule), and below 10% the queue parks entirely until charging.
- The queue is strictly FIFO by default. The note the user is currently looking at can be bumped to the front by tapping Transcribe Now on it.
- A note cannot be included in a return while it is Queued or Transcribing. The Outbox shows such notes as "Waiting for transcription", and SYNC RETURN excludes them and says so plainly ("2 notes not returned — still transcribing; they will go in the next return"). There is no way to return an unfinished note as audio instead (section 2.6): it stays on the tablet until its transcript is Done, then returns as text like every other note.

**Battery and thermal behaviour.**

- Transcription is CPU-sustained work on a passively cooled tablet: expect warmth and meaningful battery drain on long queues. The app shows a plain battery note in the queue view when the queue holds more than about 10 minutes of audio: "Long queue — transcribing uses battery. Plug in if you can."
- Below 20% battery, new transcription jobs are queued but not started until the user confirms or the tablet is charging. Recording is never blocked by this rule — capture first, transcribe later.
- If the device reports thermal throttling, the queue pauses between segments rather than mid-segment, and resumes automatically. Segment-sized jobs are what make this pause-and-resume clean.

### 10.4 Mandatory on-device benchmark — before the model is locked

No model is locked for v1 until this benchmark runs on the **actual TCL device**. Emulator or desktop numbers do not count.

Procedure:

- [ ] Record two samples in the app on the TCL, in a normal room, at normal speaking distance: Sample A, 60 seconds of dictation including at least two proper nouns, one ticket-style ID, and one trigger phrase; Sample B, 180 seconds of continuous dictation.
- [ ] With airplane mode on, transcribe both samples with `TRANSCRIBER=parakeet` (int8 build where available). Record for each sample: wall-clock time, real-time factor (processing time divided by audio duration), and a word-error judgement by eye — count substitutions, deletions, and missed words against what was said, and note proper-noun and number accuracy separately.
- [ ] Record battery drop and subjective warmth for the 180-second job.
- [ ] Write the results into the project benchmark log (date, model build, RTF for both samples, error notes). This log is the evidence for the lock decision and for any later fallback move.
- [ ] **Pass bar for locking Parakeet:** the 180-second sample completes without failure, its RTF is acceptable for the workflow (as a guide, the user can keep working while it runs — an RTF up to about 1.0 is workable given the background queue; materially worse than that needs the fallback discussion), and errors by eye do not change the meaning of sentences or systematically destroy names, IDs, and numbers.
- [ ] If Parakeet fails the pass bar, run the same two samples down the fallback ladder (section 10.6) and lock the first engine that passes. Record that decision and the flag value in the setup checklist.

### 10.5 Transcript formatting standard

One format, whichever engine from section 10.6 produced the text:

```markdown
---
note_id: n-20261021-0942-01
item_id: example-doc
packet_id: 2026-10-21_p1
created_at: 2026-10-21T09:42:00-04:00
duration_sec: 48
engine: sherpa-onnx-parakeet-tdt-0.6b-v3-int8
segments: 1
page_markers: 0s=p7, 31s=p8
---

[00:00 · p.7] The rollout dates don't account for the freeze in December.
Action item: ask Priya for the actual freeze calendar before I approve this.
```

Rules:

- Verbatim text with engine punctuation. No cleanup pass, no disfluency removal, no paraphrase. Fillers the engine emits stay; the user's edit pass is where wording is finalised.
- Timestamp and page annotations at segment and page-marker boundaries, in the bracket form shown. They are navigation aids, not content.
- Trigger phrases stay in the body exactly as spoken. Their copies in the Actions tab are copies — the transcript is never altered by extraction.
- `transcript.md` is the machine transcript and is immutable after creation. User edits create `transcript_user_edited.md` with the same header plus `edited_from: transcript.md` and an edit timestamp. Downstream, the edited file is the final version; both text files ship in the return package — and the audio ships in no package, ever (section 2.6).
- Star markers from Meeting Mode appear as `[star 03:12]` lines at the marked position.

### 10.6 On-tablet fallback ladder

If Parakeet is too slow or too inaccurate on the G80 — judged by the benchmark in section 10.4, or by real use against the same pass bar — move **down the ladder on the tablet**. There is no off-tablet rung.

| Rung | Engine (all via sherpa-onnx, on-tablet) | When to use it |
| --- | --- | --- |
| 1 | Parakeet TDT 0.6B v3, int8 | Default. Best accuracy candidate with mature ONNX support. |
| 2 | Smaller sherpa-onnx model: Whisper base or small via sherpa-onnx, or a Moonshine-class model, or a streaming Zipformer-class model | Parakeet misses the pass bar on speed or accuracy. Trade some accuracy for a materially better RTF, or vice versa, based on what the benchmark showed. |
| 3 | Smallest and fastest available sherpa-onnx model | Last resort for a usable offline transcript on this hardware. Accuracy limits are stated to the user in the setup checklist, and the user-edit pass becomes the expected final step on every note. |

Switching rungs is the `TRANSCRIBER` flag plus a model download during a setup window — no code change, no data migration. Existing transcripts are never re-generated after a switch; the engine that made each one is recorded in its header.

### 10.7 What transcription must never do

- Never run on the PC or in a cloud service, under any flag, in v1.
- Never overwrite a user-edited transcript.
- Never summarise, clean up meaning, or re-order sentences (see section 7).
- Never block recording. Audio capture always works, even with no model downloaded; transcription queues until a model exists.
- Never include audio in a return package, an email return, or any other off-tablet transfer — no format, no filename, no setting, no exception (section 2.6). Only transcript text (and typed note text) returns.

## 11. Daily workflow and runbook

The workflow is the product. The app and scripts exist to make three batches and two long offline blocks feel routine.

| Time | Mode | What happens |
| --- | --- | --- |
| Before 08:30 | Offline, pen and paper | Write the day's top 3 from memory on a blank page, before opening any device. |
| 08:30 | Batch 1 — PC, about 20 min | `packet_receive` for any late returns (present verbatim; execute only user-confirmed tasks from their trigger lines, section 9.3), confirm Packet 1's item list and scope with the PC agent, `packet_build` Packet 1, sync tablet, verify the packet on the tablet, airplane mode on, laptop closed. |
| Morning block | Offline — tablet | Read, annotate, record attached voice notes, close items with the one-sentence decision note. Transcription queue runs in the background on the tablet. |
| 12:30 | Batch 2 — PC, about 15 min | Check the tablet transcription queue is empty (notes still transcribing stay on the tablet for the next return — they are never returned as audio), Sync Return, `packet_receive` (present verbatim, propose tasks from trigger lines, execute and report only confirmed ones, carry unconfirmed proposals into item 0 labelled as unconfirmed), confirm scope, `packet_build` Packet 2 with last block's notes as item 0, sync, airplane mode on, laptop closed. |
| Afternoon block | Offline — tablet | As morning. Meetings are joined in Teams (section 6.7); Packet Meeting Mode sits alongside for the agenda and Star marks, and debriefs are recorded straight after each meeting. |
| 16:30 | Batch 3 — PC, about 20–30 min | Sync Return, `packet_receive` with the same present/propose/confirm/execute flow (any outward send needs its own yes on the exact final content), type final decisions into work systems yourself, triage any remaining Quick Notes on the tablet, optionally confirm scope and build an evening packet. |

Rules that hold every day:

- The laptop stays closed outside batches. A question that occurs mid-block is written in the packet margins or captured as a "Question:" voice note, not answered by opening the laptop.
- A batch that runs long is still one batch: finish the sync, close the laptop, note the overrun honestly if it keeps happening — the fix is a smaller packet, not a fourth batch.
- Wednesdays or meeting-heavy days compress the blocks, not the principle: packets get smaller, batches stay at three.
- Outlook and Teams are opened deliberately, not grazed: email and Teams messaging are checked on purpose in Outlook/Teams, meetings are joined in Teams, and in Work Mode their notifications stay off except Teams meeting reminders / starting alerts (section 5.4).

Hardware rules that hold every day (section 2.7):

- **Charge overnight, every night.** Charging is 18 W and slow (L3): a dead tablet in the morning is not quickly revived, so the day starts from the overnight charge, not from a morning top-up. The charger lives at the batch desk.
- **Sync plugged in, on 5 GHz.** Every batch sync happens with the charger connected on the home 5 GHz SSID (L2). If the sync screen shows battery below 30% before a batch, charge first where the schedule allows.
- **No benchmarks or builds unplugged.** The section 10.4 benchmark and any Maintenance Mode build/download session run plugged in. Sustained transcription plus a slow charger is a losing race.
- **Carry posture.** The tablet is 500 g with no Gorilla Glass (L7): it stays in its flip case outside the desk, and long reading blocks are at the desk or propped, not held one-handed.

