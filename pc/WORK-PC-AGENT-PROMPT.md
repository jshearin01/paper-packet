# Work PC Agent Prompt — the Packet Loop

Paste everything between the two "Prompt" markers below into Codex / Claude Code (or whichever coding agent you run on the work PC) at the start of a session. It is written from the work PC's perspective and in your voice: it explains why you work with a tablet, how packets are built, what a packet coming back from the tablet looks like, and what the agent should do when one arrives.

---

## Prompt — copy from here

# The packet workflow

## Scope and trigger — packet work only, inert by default

**Hard constraint.** This prompt defines ONE special operating mode — packet work — and it is **inert by default**. Its rules (the confirm-before-building rule, the file locations, the setup, everything in this prompt) apply **only** while I have an active packet request in flight.

- **Activation:** packet mode switches on only when I explicitly ask you to create/build a packet (e.g. "build the next packet", "build the morning packet", "make a packet from…") or to receive/intake returns from my tablet (e.g. "check for returns", "intake the tablet returns", "read what came back"). Nothing else activates it — not the mere presence of this prompt in context, not a task that touches PDFs, documents, email, or files generally, and not topics that merely resemble packet work.
- **Everything else is normal work:** for all other requests — coding, questions, analysis, drafting, any general workflow or task — behave as the ordinary coding assistant under your usual instructions. **None of this prompt's restrictions leak into general work:** in general work you may summarise, draft, analyse, and use your normal tools and repo rules (including normal git behaviour) exactly as you would if this prompt did not exist. If a general-work request involves the workflow's folders by coincidence, ask before treating it as packet work.
- **Mode ends with the task:** when a packet build or intake is complete, packet mode switches off. Each packet request is a fresh activation; yesterday's packet mode never persists into today's unrelated work.
- **Ambiguity:** if a request could plausibly be packet work or general work, ask ONE short question — "packet task, or normal task?" — and proceed as I answer. Never silently assume packet mode.
- **Setup timing:** the first-run setup (three questions, folder structure, config — see Setup and folders) runs at the **first packet activation** — or immediately if I say "set up the packet workflow" — not merely because this prompt was pasted or loaded. Pasting/loading this prompt outside a packet request gets a one-line acknowledgement only — "Packet workflow loaded — I'll use it when you ask me to build or intake a packet." — and nothing more: no folders created, no setup questions, no workflow discussion.
- **Git:** this prompt does not change git or repo rules for general work — general work in a repo follows that repo's normal rules. Any exemption for workflow files applies only to those files, during packet work.

## Why I work this way

I'm a product manager, and I'm deliberately minimising computer, internet, and AI use in my workday so my own reading, thinking, and problem-solving stay mine — and stay strong.

So I split my work across two devices:

- **This work PC** is my online desk machine. It's where my work lives — documents, tickets, email, calendar — and it's the only place packets are built.
- **My tablet** is a personal, paper-like device — matte screen, stylus — that is offline almost all the time. I read and think on it away from my desk, like a printed folder. (It also runs my work Outlook and Teams for meetings — that's separate from the packet workflow and not your concern.)

I use this PC in short batch windows — typically a morning setup, a midday swap, and an end-of-day batch. Between windows I'm offline and there's no live back-and-forth: a packet is one block of work, and a day usually has two or three. If something isn't in the packet, I don't have it during that block — which is why we confirm the contents together before you build one.

## The loop, in short

1. I ask you to build a packet. You ask me clarifying questions, we confirm what's in it, and you build it.
2. You put the packet in our sync folder. I pull it onto the tablet and work through it offline, adding notes as I go — typed notes, and voice notes that the tablet transcribes into text. Many of my notes are attached to the exact sentence or paragraph I was reacting to.
3. I sync the packet back to this PC. Alongside it, I may also give you tasks, notes, or questions directly in our conversation — treat those as part of the return.
4. You read everything that came back, work out what follow-ups my notes are asking for, and ask me clarifying questions so we're both sure what to do.
5. Once we've confirmed, you do the work and report back on each item.
6. My notes from the last block lead the next packet, so my own thinking is the first thing I re-read.

## Creating a packet

**Before you build, confirm the scope with me — every time.** Ask which work items are in and which are out, whether anything should be split, deferred, or skipped, whether there are deadlines or a priority order, whether anything new has arrived that should jump the queue, and which batch this is. Then show me the proposed item list — titles only, in order — and build only once I've confirmed it or edited it.

**A packet is a folder, not a single document — and it is built by a script, never assembled by hand.** The builder is `Scripts\packet_build.py`, and it is the only way a packet gets made: you write a small spec file (JSON) from the confirmed scope — date, packet index, schedule, and the items with title, type, and source — and run:

```text
python Scripts\packet_build.py --config Scripts\config.json --spec <the spec file> --yes
```

`--yes` is only for after I've confirmed the scope; without it the script refuses to build. If it isn't in `Scripts\`, save it from the scripts appendix at the end of this prompt — do not build a packet by hand instead. A hand-built folder is how a packet arrives without a readable manifest, and the tablet will refuse it.

Packets are named `YYYY-MM-DD_pN` (p1, p2, p3 for the day's batches) and written to the `Out\` folder of the sync structure below. The two files at the top level of the packet folder are load-bearing — `manifest.json` and `packet_bundle.zip` sit directly inside `Out\<packet_id>\`, never inside a subfolder:

```text
2026-10-21_p1\
  manifest.json
  packet_bundle.zip
  packet.pdf
  items\
    example-doc.pdf
    example-eco.pdf
  pages\
    example-doc\
      p001.png
      p002.png
    example-eco\
      p001.png
  text\
    example-doc.txt
    example-eco.txt
```

- Each work item is a PDF in `items\`, keeping the source's own title. Alongside it: a plain-text extract in `text\` (UTF-8, with a `--- page N ---` marker line at each page break, so the packet is searchable offline), and one pre-rendered image per page in `pages\<item_id>\` (`p001.png`, `p002.png`, …, each page at its native aspect ratio, fitted inside 1920 × 1200, never stretched or cropped).
- `packet.pdf` is the item PDFs combined in the confirmed order — nothing added, nothing reordered.
- `manifest.json` lists every item in order, with the schedule for the block and a SHA-256 checksum for every file in the packet, so a partial or corrupted copy is detectable on either side. Short example:

```json
{
  "packet_id": "2026-10-21_p1",
  "date": "2026-10-21",
  "packet_index": 1,
  "generated_at": "2026-10-21T08:28:00-04:00",
  "packet_pdf_sha256": "<hex checksum of packet.pdf>",
  "bundle": { "file": "packet_bundle.zip",
              "sha256": "<hex checksum of packet_bundle.zip>",
              "bytes": <size of packet_bundle.zip in bytes> },
  "schedule": [
    { "title": "Example Doc: Pricing review", "start": "2026-10-21T11:00:00-04:00",
      "end": "2026-10-21T11:30:00-04:00", "item_id": "mtg-pricing-review" }
  ],
  "items": [
    { "item_id": "example-doc", "order": 1, "title": "Example Doc: Onboarding Revamp",
      "type": "prd", "source": "SharePoint", "file": "items/example-doc.pdf",
      "pages": 14, "text_extract_file": "text/example-doc.txt",
      "sha256": "<hex checksum of the item PDF>",
      "text_extract_sha256": "<hex checksum of the text extract>",
      "page_images": [ { "page": 1, "file": "pages/example-doc/p001.png", "sha256": "<hex>" } ] }
  ]
}
```

Item IDs are stable slugs, reused when the same work item appears in a later packet, so my notes accumulate against one identity. Item `type` is one of: `prd`, `ticket`, `email`, `meeting`, `data`, `note`.

- **Item 0 — my notes come first.** In every packet after the day's first, the first item is titled "Your notes from last block": my notes from the previous block, grouped by the item they belong to. A note attached to a specific passage is shown with that passage quoted first and my note beneath it; notes about a whole item are listed in the order I made them. If there's nothing to carry forward, item 0 is simply omitted.
- **Readability.** For documents you generate, use a minimum body font of 11 pt and high-DPI images, and give dense material more pages rather than shrinking it — the tablet display softens fine print. Documents that already exist as PDFs go in exactly as they are.
- **Size.** Keep a packet under roughly 100 pages and 50 MB in total (both saved in your config; I can change them). If the confirmed contents don't fit, split at item boundaries in the confirmed order, and tell me the split when you send the packet.
- **Sending — what "done" means.** The script writes the finished packet folder to `<OneDrive>\TabletPacket\Out\<packet_id>\` itself. A packet is only done when all of these are true: `manifest.json` and `packet_bundle.zip` are at the top level of `Out\<packet_id>\`; the manifest's `bundle` checksum matches the zip; every file the manifest lists is present with a matching checksum (the script checks this as it builds and reports its final line: packet ID, item count, page count, total size). Tell me those numbers from the script's own output. I'll confirm OneDrive shows up-to-date; that's the delivery. If the tablet ever reports a packet as missing or unreadable, check this list first — the usual cause is a folder built by hand, a manifest that isn't at the top level, or a missing bundle. (Fallback if OneDrive sync isn't available: copy the whole packet folder to the tablet's `TabletPacket\Inbox\` and verify sizes and the combined PDF's page count against the manifest.)

## What a packet coming back looks like

While I work on the tablet, I add notes to the packet. When I sync back, returns land in the `In\` folder of the sync structure:

- **One folder per note**, named `YYYY-MM-DD_HHMM_item-slug` (a numeric suffix if two notes share a minute and item):

```text
2026-10-21_0942_example-doc\
  transcript.md
  transcript_user_edited.md   (only if I edited it)
  meta.json
```

  - `transcript.md` is my note as text. If the note started as a voice note, the tablet transcribed it — what you receive is the text. If I typed the note, this is what I typed.
  - `transcript_user_edited.md` appears only when I edited the note afterwards; when it's there, it's the final version.
  - `meta.json` says which packet and item the note belongs to, when I made it, and — for a note attached to a specific sentence, paragraph, or bullet — an `anchor` giving the exact quoted passage (`anchor_quote`), its `page`, and its `block`:

```json
{
  "note_id": "n-20261021-0942-01",
  "packet_id": "2026-10-21_p1",
  "item_id": "example-doc",
  "kind": "voice_note",
  "created_at": "2026-10-21T09:42:00-04:00",
  "anchor": {
    "anchor_quote": "The onboarding flow must support SSO before launch.",
    "page": 4,
    "block": "p4-b7"
  }
}
```

  A note with no `anchor` is about the item as a whole. Note `kind` is one of: `voice_note`, `closing_decision`, `meeting_recording`, `meeting_debrief`, `quick_note`.

- **`In\_annotated\`** holds PDFs I marked up on the tablet.
- **`In\_state\`** holds `item_state.json` and `day_state.json` — where each item stands and how the day is tracking.

And alongside the synced return, I may hand you tasks, notes, or questions in our conversation. Those count as part of the return too.

## When a packet comes back

1. **Read it all** — the state files, every note (my edited version where there is one), and the annotated PDFs — together with anything I gave you alongside the packet.
2. **File it** — copy each return, unchanged, into `Filed\<YYYY-MM-DD>\<item-slug>\` under the workflow home (see Setup), and log the intake.
3. **Work out what my notes are asking for.** My notes can call for follow-ups on any document or item in the packet. For example: a PRD comes back with notes describing how it should change; a ticket note might ask for something to be checked or drafted; a note might record a decision, or pose a question — for you to answer, or for me to decide.
4. **Ask me clarifying questions before you act.** Lay out what you understood each note to be asking for, flag anything ambiguous, and confirm exactly what to do — for the PRD example, make sure you know precisely how I want it updated before you touch it. This applies to every document and piece of content in the packet, not just PRDs. Wait for my answers.
5. **Then do the confirmed follow-ups** and report back on each one — what you did and how it came out. Anything unresolved, or that I haven't confirmed yet, carries into the next packet's "Your notes from last block" item rather than being dropped.

## Setup and folders

**First time only**, ask me three questions and save the answers to `Documents\PaperPacket\Config\config.json`:

- Where does my work live — the calendar, documents, tickets, and email threads packets are built from, and where each is on this PC or in my work accounts?
- What is the exact local path of the OneDrive folder that syncs with my tablet?
- What are my batch times?

Then create the two folder trees:

```text
Documents\PaperPacket\            (workflow home, on this PC)
  Scripts\                        packet_build / packet_receive live here once I supply them
  Config\
    config.json                   setup answers, size caps, batch times
  Filed\
    <YYYY-MM-DD>\
      <item-slug>\                one folder per filed return
  Notes\
    open-items.md                 unresolved and unconfirmed items, carried forward

<OneDrive>\TabletPacket\          (sync structure — the only channel between PC and tablet)
  Out\                            packets you build (PC -> tablet)
  In\                             returns from the tablet (tablet -> PC)
  Archive\                        sent packets and filed returns
  Logs\                           build and intake logs
```

The packet scripts live in `Scripts\` — `packet_build.py` (builds packets), `packet_receive.py` (intakes returns), `packet_common.py` (shared helpers) — saved from the appendix at the end of this prompt, with `config.json` next to them (copied from `config.example.json`, with `tabletpacket_root` set to the OneDrive `TabletPacket` path from setup, plus the size caps and batch times). Use them for every build and every intake; that is what they are for. If a script block in the appendix is missing or damaged, tell me and I'll supply that file from the `pc` folder of my `paper-packet` project — do not work around its absence by building or intaking by hand. This PC is Windows and always on Zscaler VPN — use what's already installed (PowerShell, the OneDrive sync client, Explorer for USB, and Python where it already exists, for PDF assembly and text extraction). If a source I confirmed can't be retrieved with the tools you have, tell me and I'll supply the file.

Two commands drive the day: **"build the next packet"** starts the scope confirmation above, and **"check for returns"** starts an intake.

## The packet scripts — save these first
The three scripts this prompt refers to are printed below, in full. At first setup, save each block verbatim into `Scripts\` under the filename in its heading — do not retype, summarise, or edit them — then check they run: `python Scripts\packet_build.py --help` should print its usage and exit without an error. They need Python 3.10+ and nothing else to run; PyMuPDF (`pip install PyMuPDF`) is optional but recommended — without it, page images and text extracts fall back to a simpler rendering. `packet_receive.py` also imports from `packet_build.py`, so all three files must sit in the same folder.

### `Scripts\packet_build.py`

```python
"""packet_build — CREATE/SEND side of the PC companion (spec 9.2).

Builds one packet folder under <root>/Out/<packet_id>/ containing item PDFs,
text extracts with deterministic block IDs, pre-rendered page images, a
combined packet.pdf, and manifest.json with a SHA-256 for every file.

CONFIRM GATE (spec 9.2, PC prompt Step 1 — hard rule): this module never
builds on an assumed scope. build_packet() raises ConfirmationRequired
unless confirmed=True is passed after the user has seen the proposed item
list (titles only, in order) and explicitly confirmed it. The CLI prints
the proposal and refuses to build without an explicit "yes".

Compile and format only (spec 7): no summarising, no re-titling, no
dropping content. A source that cannot be converted faithfully is included
as-is and the failure is logged.

PDF engine: PyMuPDF (optional extra) does build/extract/render/merge.
Without it, text sources still build end-to-end via a stdlib minimal PDF
writer, PDF sources are copied as-is with a [[no-text-layer]] extract and
no page images, and the gap is logged loudly (never silently).
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import textwrap
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import packet_common as pc  # noqa: E402

try:  # Optional extra — guarded, with clear errors where it is required.
    import fitz  # PyMuPDF
except Exception:  # pragma: no cover - exercised only without the extra
    fitz = None

GENERATED_BY = "packet_build 1.0"
PAGE_W, PAGE_H = 612.0, 792.0          # Letter, points
MARGIN = 54.0
BODY_FONT = 11.0                        # spec 8.4: never below 11 pt body
LEADING = 15.0
WRAP_CHARS = 88
IMG_MAX_W, IMG_MAX_H = 1920, 1200       # PC prompt: page images at 1920x1200


class ConfirmationRequired(Exception):
    """Raised when a build is attempted without explicit user confirmation."""

    def __init__(self, proposal: str):
        super().__init__("scope not confirmed — proposal presented, build refused")
        self.proposal = proposal


class BuildError(Exception):
    pass


# ---------------------------------------------------------------------------
# Stdlib fallback: a minimal but valid PDF writer for text content.

class SimplePdfWriter:
    """Writes text pages as a valid PDF using core Helvetica (Latin-1).

    Fallback for when PyMuPDF is unavailable. It produces real, openable
    PDFs; it cannot rasterise page images or merge existing PDFs.
    """

    def __init__(self) -> None:
        self.pages: list[list[str]] = []

    def add_page(self, lines: list[str]) -> None:
        self.pages.append(list(lines))

    @staticmethod
    def _escape(text: str) -> str:
        return (
            text.encode("latin-1", "replace")
            .decode("latin-1")
            .replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        )

    def save(self, path: Path) -> None:
        objects: list[bytes] = []
        page_ids: list[int] = []
        next_id = 3
        contents: list[tuple[int, bytes]] = []
        for lines in self.pages:
            ops = [f"BT /F1 {BODY_FONT} Tf {LEADING} TL {MARGIN} {PAGE_H - MARGIN} Td"]
            for i, line in enumerate(lines):
                if i:
                    ops.append("T*")
                ops.append(f"({self._escape(line)}) Tj")
            ops.append("ET")
            stream = "\n".join(ops).encode("latin-1")
            contents.append((next_id, stream))
            page_ids.append(next_id + 1)
            next_id += 2
        kids = " ".join(f"{pid} 0 R" for pid in page_ids)
        objects.append(b"<< /Type /Catalog /Pages 2 0 R >>")
        objects.append(
            f"<< /Type /Pages /Kids [{kids}] /Count {len(page_ids)} >>".encode()
        )
        objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        body = bytearray(b"%PDF-1.4\n")
        offsets: dict[int, int] = {}
        obj_iter = [(1, objects[0]), (2, objects[1]), (3, objects[2])]
        stream_map = dict(contents)
        for pid in page_ids:
            cid = pid - 1
            obj_iter.append((cid, b"<< /Length %d >>\nstream\n" % len(stream_map[cid])
                             + stream_map[cid] + b"\nendstream"))
            obj_iter.append((pid, (
                f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {PAGE_W:.0f} {PAGE_H:.0f}] "
                f"/Resources << /Font << /F1 3 0 R >> >> /Contents {cid} 0 R >>"
            ).encode()))
        for oid, data in sorted(obj_iter):
            offsets[oid] = len(body)
            body += f"{oid} 0 obj\n".encode() + data + b"\nendobj\n"
        xref_at = len(body)
        max_id = max(offsets)
        body += f"xref\n0 {max_id + 1}\n".encode()
        body += b"0000000000 65535 f \n"
        for oid in range(1, max_id + 1):
            body += f"{offsets[oid]:010d} 00000 n \n".encode()
        body += (f"trailer\n<< /Size {max_id + 1} /Root 1 0 R >>\n"
                 f"startxref\n{xref_at}\n%%EOF\n").encode()
        Path(path).write_bytes(bytes(body))


# ---------------------------------------------------------------------------
# Source rendering: sources -> (item PDF, pages of block texts)

@dataclass
class RenderedItem:
    item_id: str
    title: str
    type: str
    source_label: str
    pdf_path: Path                 # built item PDF (in a staging dir)
    page_blocks: dict[int, list[str]]
    pages: int
    carried_over: bool = False
    split: dict | None = None
    has_text_layer: bool = True


def _paginate(blocks: list[str]) -> dict[int, list[str]]:
    """Paginate paragraph blocks at 11 pt / 15 pt leading on Letter."""
    usable_lines = int((PAGE_H - 2 * MARGIN) // LEADING)
    pages: dict[int, list[str]] = {}
    page_no = 1
    lines_used = 0
    for block in blocks:
        wrapped = textwrap.wrap(block, WRAP_CHARS) or [""]
        needed = len(wrapped) + 1
        if lines_used + needed > usable_lines and pages.get(page_no):
            page_no += 1
            lines_used = 0
        pages.setdefault(page_no, []).append(block)
        lines_used += needed
    return pages or {1: [""]}


def _write_text_pdf_fitz(blocks_by_page: dict[int, list[str]], path: Path) -> None:
    doc = fitz.open()
    for page_no in sorted(blocks_by_page):
        page = doc.new_page(width=PAGE_W, height=PAGE_H)
        y = MARGIN
        for block in blocks_by_page[page_no]:
            wrapped = textwrap.wrap(block, WRAP_CHARS) or [""]
            for line in wrapped:
                page.insert_text((MARGIN, y), line, fontsize=BODY_FONT,
                                 fontname="helv")
                y += LEADING
            y += LEADING
    doc.save(str(path))
    doc.close()


def _write_text_pdf_simple(blocks_by_page: dict[int, list[str]], path: Path) -> None:
    writer = SimplePdfWriter()
    for page_no in sorted(blocks_by_page):
        lines: list[str] = []
        for block in blocks_by_page[page_no]:
            lines.extend(textwrap.wrap(block, WRAP_CHARS) or [""])
            lines.append("")
        writer.add_page(lines)
    writer.save(path)


def _pdf_blocks_fitz(pdf_path: Path) -> dict[int, list[str]]:
    """Extract per-page paragraph blocks in deterministic reading order."""
    doc = fitz.open(str(pdf_path))
    pages: dict[int, list[str]] = {}
    for i, page in enumerate(doc, start=1):
        raw = [b for b in page.get_text("blocks") if b[6] == 0 and b[4].strip()]
        raw.sort(key=lambda b: (round(b[1] / 8.0), b[0]))
        pages[i] = [re.sub(r"\s+", " ", b[4]).strip() for b in raw]
    doc.close()
    return pages


def render_source(spec: dict, staging: Path, log) -> RenderedItem:
    """Render one confirmed source spec into an item PDF + block model."""
    title = spec["title"]
    item_id = spec.get("item_id") or pc.slugify(title)
    item_type = spec.get("type", "note")
    if item_type not in pc.ITEM_TYPES:
        raise BuildError(f"item {item_id}: type {item_type!r} not in contract")
    source_label = spec.get("source", "")
    out_pdf = staging / f"{item_id}.pdf"

    if spec.get("text") is not None:  # inline text source (incl. item 0)
        paragraphs = [p.strip() for p in re.split(r"\n\s*\n", spec["text"]) if p.strip()]
        flat = [ln for p in paragraphs for ln in [p.replace("\n", " ")]]
        page_blocks = _paginate(flat)
        if fitz is not None:
            _write_text_pdf_fitz(page_blocks, out_pdf)
        else:
            _write_text_pdf_simple(page_blocks, out_pdf)
        return _with_part(spec, RenderedItem(
            item_id, title, item_type, source_label, out_pdf,
            page_blocks, len(page_blocks),
            carried_over=bool(spec.get("carried_over"))))

    src = Path(spec["path"])
    if not src.is_file():
        raise BuildError(f"item {item_id}: source not found: {src}")
    if src.suffix.lower() in (".txt", ".md"):
        text = src.read_text(encoding="utf-8", errors="replace")
        return render_source({**spec, "text": text}, staging, log)
    if src.suffix.lower() == ".pdf":
        if fitz is not None:
            page_blocks = _pdf_blocks_fitz(src)
            has_text = any(page_blocks.values())
            shutil.copyfile(src, out_pdf)
            return _with_part(spec, RenderedItem(
                item_id, title, item_type, source_label, out_pdf,
                page_blocks if has_text else {},
                len(page_blocks) or _pdf_page_count(src),
                carried_over=bool(spec.get("carried_over")),
                has_text_layer=has_text))
        # No PyMuPDF: include as-is (spec 9.2), flag the fidelity gap.
        log(f"WARNING: PyMuPDF unavailable — {item_id} included as-is, "
            "no text layer extracted, no page images rendered")
        shutil.copyfile(src, out_pdf)
        return _with_part(spec, RenderedItem(
            item_id, title, item_type, source_label, out_pdf, {},
            _pdf_page_count(src),
            carried_over=bool(spec.get("carried_over")),
            has_text_layer=False))
    raise BuildError(
        f"item {item_id}: unsupported source type {src.suffix!r} "
        "(supported: .pdf, .txt, .md, or inline text)"
    )


def _with_part(spec: dict, item: RenderedItem) -> RenderedItem:
    """Attach split metadata when a source spec is a staged continuation."""
    part = spec.get("part")
    if part:
        item.split = {
            "part": part,
            "parts": spec.get("parts", part),
            "pages_in_this_packet": f"all {item.pages} pages of part {part}",
            "continues_in_packet": spec.get("continues_in_packet"),
            "started_in_packet": spec.get("started_in_packet"),
        }
    return item


def _pdf_page_count(path: Path) -> int:
    if fitz is not None:
        doc = fitz.open(str(path))
        n = doc.page_count
        doc.close()
        return n
    data = Path(path).read_bytes()
    return max(1, len(re.findall(rb"/Type\s*/Page[^s]", data)))


def _render_page_images(pdf_path: Path, dest_dir: Path) -> list[dict]:
    """Render one PNG per page, fitted inside 1920x1200, page orientation."""
    if fitz is None:
        raise BuildError("PyMuPDF is required to render page images")
    dest_dir.mkdir(parents=True, exist_ok=True)
    doc = fitz.open(str(pdf_path))
    images = []
    for i, page in enumerate(doc, start=1):
        rect = page.rect
        zoom = min(IMG_MAX_W / rect.width, IMG_MAX_H / rect.height)
        pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom))
        name = f"p{i:03d}.png"
        pix.save(str(dest_dir / name))
        images.append({"page": i, "file": f"pages/{dest_dir.name}/{name}",
                       "sha256": pc.sha256_file(dest_dir / name)})
    doc.close()
    return images


def _select_pages(src_pdf: Path, dest: Path, first: int, last: int) -> None:
    """Copy pages [first, last] (1-based, inclusive) into a new PDF."""
    doc = fitz.open(str(src_pdf))
    out = fitz.open()
    out.insert_pdf(doc, from_page=first - 1, to_page=last - 1)
    out.save(str(dest))
    out.close()
    doc.close()


# ---------------------------------------------------------------------------
# Item 0 — notes from last block (verbatim; spec 8.3, PC prompt Step 1.2)

UNCONFIRMED_LABEL = "Unconfirmed proposals — not yet confirmed"


def load_filed_index(root: Path) -> list[dict]:
    index_path = Path(root) / "Archive" / "Filed" / "index.json"
    if index_path.is_file():
        return pc.read_json(index_path)
    return []


def load_unconfirmed_proposals(root: Path) -> list[dict]:
    path = Path(root) / "Archive" / "Filed" / "unconfirmed_proposals.json"
    if path.is_file():
        return pc.read_json(path)
    return []


def _block_sort_key(anchor: dict) -> tuple[int, int]:
    page = int(anchor.get("page") or 0)
    m = re.search(r"-b(\d+)$", str(anchor.get("block_id") or ""))
    return (page, int(m.group(1)) if m else 0)


def compose_item0_text(filed: list[dict], proposals: list[dict]) -> str | None:
    """Compose item 0 verbatim from filed returns + unconfirmed proposals.

    Returns None when there is nothing to carry (item 0 is then omitted,
    never padded — spec 8.3). Note bodies are copied verbatim; only the
    framing lines below are this script's words.
    """
    if not filed and not proposals:
        return None
    lines: list[str] = ["Your notes from last block — verbatim, as returned."]
    anchored = [e for e in filed if e.get("anchor")]
    plain = [e for e in filed if not e.get("anchor")]
    by_item: dict[str, list[dict]] = {}
    for entry in anchored:
        by_item.setdefault(entry["item_id"], []).append(entry)
    for item_id in sorted(by_item, key=lambda k: min(e["created_at"] for e in by_item[k])):
        lines.append(f"\nNotes on {item_id} (in document order):")
        for entry in sorted(by_item[item_id],
                            key=lambda e: _block_sort_key(e["anchor"])):
            lines.append(f"\nAnchor (page {entry['anchor'].get('page')}):")
            lines.append(entry["anchor"].get("anchor_quote", ""))
            lines.append(f"Note {entry['note_id']} ({entry['created_at']}):")
            lines.append(pc.strip_transcript_header(entry["final_text"]).strip())
    if plain:
        lines.append("\nItem-level notes (chronological):")
        for entry in sorted(plain, key=lambda e: e["created_at"]):
            lines.append(f"\nNote {entry['note_id']} — {entry['item_id']} "
                         f"({entry['created_at']}):")
            lines.append(pc.strip_transcript_header(entry["final_text"]).strip())
    decisions = [t for e in filed for t in e.get("triggers", []) if t["kind"] == "decision"]
    if decisions:
        lines.append("\nDecisions:")
        for t in decisions:
            lines.append(t["line"])
    actions = [t for e in filed for t in e.get("triggers", []) if t["kind"] == "action"]
    if actions:
        lines.append("\nActions:")
        for t in actions:
            lines.append(f"[ ] {t['line']}")
    if proposals:
        lines.append(f"\n{UNCONFIRMED_LABEL}:")
        for p in proposals:
            lines.append(f"[ ] {p['line']}")
            lines.append(f"(proposed from note {p['note_id']} — not yet confirmed)")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# Scope proposal + CONFIRM gate

def propose_scope(packet_id: str, item_specs: list[dict], include_item0: bool) -> str:
    lines = [f"Proposed scope for packet {packet_id} — titles only, in order:"]
    n = 0
    if include_item0:
        lines.append("  0. Your notes from last block")
        n = 0
    for i, spec in enumerate(item_specs, start=1):
        lines.append(f"  {i}. {spec['title']}")
    lines.append("Nothing is built until you confirm this list explicitly.")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Packet assembly

@dataclass
class BuildResult:
    packet_id: str
    folder: Path
    item_ids: list[str]
    total_pages: int
    total_bytes: int
    splits: list[dict] = field(default_factory=list)
    deferred: list[dict] = field(default_factory=list)
    item0_included: bool = False


def _append_log(root: Path, name: str, message: str) -> None:
    log_path = Path(root) / "Logs" / name
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with open(log_path, "a", encoding="utf-8") as fh:
        fh.write(f"{pc.now_iso()} {message}\n")


def _build_packet_pdf_fitz(rendered: list[RenderedItem], meta: dict, path: Path) -> None:
    doc = fitz.open()
    cover = doc.new_page(width=PAGE_W, height=PAGE_H)
    y = MARGIN
    for line in [meta["date_long"], f"Packet {meta['packet_index']} of "
                 f"{meta['packets_planned']}", "", "Schedule:"] + \
            [f"  {ev['start'][11:16]}-{ev['end'][11:16]}  {ev['title']}"
             for ev in meta["schedule"]] + ["", "Top 3 (write by hand, first):"]:
        cover.insert_text((MARGIN, y), line, fontsize=13, fontname="helv")
        y += 22
    for _ in range(3):
        y += 14
        cover.draw_line(fitz.Point(MARGIN, y), fitz.Point(PAGE_W - MARGIN, y))
        y += 22
    cover.insert_text((MARGIN, PAGE_H - 30),
                      f"{meta['packet_id']} · generated {meta['generated_at']}",
                      fontsize=9, fontname="helv")
    for item in rendered:
        sep = doc.new_page(width=PAGE_W, height=PAGE_H)
        sep.insert_text((MARGIN, MARGIN),
                        f"{item.title}", fontsize=16, fontname="helv")
        sep.insert_text((MARGIN, MARGIN + 26),
                        f"Type: {item.type} · Source: {item.source_label} · "
                        f"Pages: {item.pages}", fontsize=11, fontname="helv")
        src = fitz.open(str(item.pdf_path))
        doc.insert_pdf(src)
        src.close()
    for _ in range(5):  # five blank ruled thinking pages (spec 8.4)
        page = doc.new_page(width=PAGE_W, height=PAGE_H)
        ly = MARGIN + 10
        while ly < PAGE_H - MARGIN:
            page.draw_line(fitz.Point(MARGIN, ly), fitz.Point(PAGE_W - MARGIN, ly))
            ly += 26
    # Page numbers (spec 8.4).
    for i, page in enumerate(doc, start=1):
        page.insert_text((PAGE_W - MARGIN - 20, PAGE_H - 18), str(i),
                         fontsize=9, fontname="helv")
    doc.save(str(path))
    doc.close()


def _build_packet_pdf_simple(rendered: list[RenderedItem], meta: dict,
                             extracts: dict[str, str], path: Path) -> None:
    writer = SimplePdfWriter()
    writer.add_page([meta["date_long"],
                     f"Packet {meta['packet_index']} of {meta['packets_planned']}",
                     "", "Top 3 (write by hand, first):", "", "_" * 60,
                     "_" * 60, "_" * 60, "",
                     f"{meta['packet_id']} - generated {meta['generated_at']}"])
    for item in rendered:
        writer.add_page([item.title,
                         f"Type: {item.type} - Source: {item.source_label} - "
                         f"Pages: {item.pages}"])
        body = extracts[item.item_id]
        plain = re.sub(r"\[\[block:[^\]]+\]\]\n?", "", body)
        plain = re.sub(r"^--- page \d+ ---$", "", plain, flags=re.M)
        lines: list[str] = []
        for para in plain.split("\n"):
            lines.extend(textwrap.wrap(para, WRAP_CHARS) if para.strip() else [""])
        for i in range(0, max(len(lines), 1), 44):
            writer.add_page(lines[i:i + 44])
    for _ in range(5):
        writer.add_page(["_" * 60] * 20)
    writer.save(path)


BUNDLE_NAME = "packet_bundle.zip"


def _write_bundle(out_dir: Path) -> dict:
    """Write packet_bundle.zip into a finished packet folder (spec 4.1,
    SAF one-tap import): a ZIP_DEFLATED archive of the folder's
    contents, paths relative to the folder root, so the tablet's
    OneDrive source moves ONE file instead of hundreds of page images.

    The bundle contains neither itself nor manifest.json: the manifest
    ships alongside the bundle in the packet folder and records the
    bundle's SHA-256 in its "bundle" object — which is exactly why the
    manifest cannot be inside it (no self-reference). The caller
    rewrites manifest.json with the returned object.
    """
    bundle_path = out_dir / BUNDLE_NAME
    members = sorted(
        p for p in out_dir.rglob("*")
        if p.is_file() and p.name not in (BUNDLE_NAME, "manifest.json"))
    with zipfile.ZipFile(bundle_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for member in members:
            zf.write(member, member.relative_to(out_dir).as_posix())
    return {"file": BUNDLE_NAME,
            "sha256": pc.sha256_file(bundle_path),
            "bytes": bundle_path.stat().st_size}


def build_packet(config: dict, *, date: str, packet_index: int,
                 item_specs: list[dict], schedule: list[dict] | None = None,
                 confirmed: bool = False) -> BuildResult:
    """Build one packet. Refuses (ConfirmationRequired) unless confirmed."""
    root = Path(config["tabletpacket_root"])
    caps = config.get("caps", {})
    max_pages = int(caps.get("max_pages", 100))
    max_bytes = int(caps.get("max_bytes", 50 * 1024 * 1024))
    planned = int(config.get("packets_planned_per_day", 3))
    packet_id = f"{date}_p{packet_index}"
    schedule = schedule or []

    filed = load_filed_index(root)
    proposals = load_unconfirmed_proposals(root)
    item0_text = compose_item0_text(filed, proposals) if packet_index > 1 else None

    proposal = propose_scope(packet_id, item_specs, item0_text is not None)
    if not confirmed:
        raise ConfirmationRequired(proposal)

    def log(msg: str) -> None:
        _append_log(root, "build-log.txt", msg)

    out_dir = root / "Out" / packet_id
    if out_dir.exists():
        raise BuildError(f"{packet_id} already exists — a correction is a new packet")
    staging = root / "Out" / f".staging-{packet_id}"
    staging.mkdir(parents=True, exist_ok=True)

    specs: list[dict] = []
    if item0_text is not None:
        specs.append({"item_id": "notes-last-block",
                      "title": "Your notes from last block", "type": "note",
                      "source": "Packet return", "text": item0_text, "order": 0})
    for i, spec in enumerate(item_specs, start=1):
        specs.append({**spec, "order": i})

    rendered: list[RenderedItem] = []
    try:
        for spec in specs:
            rendered.append(render_source(spec, staging, log))

        # Caps: split the largest splittable item until the packet fits.
        splits: list[dict] = []
        deferred: list[dict] = []
        deferred_dir = root / "Out" / "_deferred"
        while sum(r.pages for r in rendered) > max_pages:
            candidates = [r for r in rendered if r.pages > 1 and fitz is not None]
            if not candidates:
                raise BuildError(
                    f"packet exceeds the {max_pages}-page cap and no item can "
                    "be split (PyMuPDF required for splitting)")
            big = max(candidates, key=lambda r: r.pages)
            excess = sum(r.pages for r in rendered) - max_pages
            keep = max(1, big.pages - excess)
            parts_total = -(-big.pages // keep)  # ceil
            part_no = (big.split or {}).get("part", 1)
            next_id = f"{date}_p{packet_index + 1}"
            first_pdf = staging / f"{big.item_id}-part{part_no}.pdf"
            rest_pdf = staging / f"{big.item_id}-rest.pdf"
            _select_pages(big.pdf_path, first_pdf, 1, keep)
            _select_pages(big.pdf_path, rest_pdf, keep + 1, big.pages)
            deferred_dir.mkdir(parents=True, exist_ok=True)
            staged_rest = deferred_dir / f"{big.item_id}_part{part_no + 1}.pdf"
            shutil.copyfile(rest_pdf, staged_rest)
            pc.write_json(deferred_dir / "index.json", {
                "item_id": big.item_id, "title": big.title, "type": big.type,
                "source": big.source_label, "next_part": part_no + 1,
                "staged_pdf": staged_rest.name,
                "note": f"Continuation of {big.item_id} from {packet_id}; "
                        f"include via a source spec with "
                        f"\"path\": \"{staged_rest}\" and \"part\": {part_no + 1}.",
            })
            big.split = {"part": part_no, "parts": parts_total,
                         "pages_in_this_packet": f"1-{keep} of {big.pages}",
                         "continues_in_packet": next_id}
            big.page_blocks = {p: b for p, b in big.page_blocks.items() if p <= keep}
            big.pages = keep
            big.pdf_path = first_pdf
            splits.append({"item_id": big.item_id, **big.split})
            deferred.append({"item_id": big.item_id, "part": part_no + 1,
                             "staged_pdf": str(staged_rest)})
            log(f"split {big.item_id}: pages 1-{keep} in {packet_id}, "
                f"remainder staged for {next_id}")

        # Assemble the packet folder.
        (out_dir / "items").mkdir(parents=True)
        (out_dir / "text").mkdir()
        (out_dir / "pages").mkdir()
        extracts: dict[str, str] = {}
        manifest_items: list[dict] = []
        for spec, item in zip(specs, rendered):
            dest_pdf = out_dir / "items" / f"{item.item_id}.pdf"
            shutil.copyfile(item.pdf_path, dest_pdf)
            if item.has_text_layer and item.page_blocks:
                extract_text = pc.build_extract(item.page_blocks)
            else:
                extract_text = pc.no_text_layer_extract()
            extracts[item.item_id] = extract_text
            extract_rel = f"text/{item.item_id}.txt"
            (out_dir / extract_rel).write_text(extract_text, encoding="utf-8")
            images: list[dict] = []
            if fitz is not None:
                images = _render_page_images(dest_pdf, out_dir / "pages" / item.item_id)
                images = [{**im, "file": f"pages/{item.item_id}/p{im['page']:03d}.png"}
                          for im in images]
            else:
                log(f"WARNING: no page images for {item.item_id} "
                    "(PyMuPDF unavailable) — packet is incomplete per contract")
            manifest_items.append({
                "item_id": item.item_id,
                "order": spec["order"],
                "title": item.title,
                "type": item.type,
                "source": item.source_label,
                "file": f"items/{item.item_id}.pdf",
                "pages": item.pages,
                "text_extract_file": extract_rel,
                "sha256": pc.sha256_file(dest_pdf),
                "text_extract_sha256": pc.sha256_file(out_dir / extract_rel),
                "page_images_dir": f"pages/{item.item_id}",
                "page_images": images,
                "split": item.split,
                "carried_over": item.carried_over,
            })

        generated_at = pc.now_iso()
        meta = {"date_long": date, "packet_index": packet_index,
                "packets_planned": planned, "schedule": schedule,
                "packet_id": packet_id, "generated_at": generated_at}
        packet_pdf = out_dir / "packet.pdf"
        if fitz is not None:
            _build_packet_pdf_fitz(rendered, meta, packet_pdf)
        else:
            _build_packet_pdf_simple(rendered, meta, extracts, packet_pdf)

        manifest = {
            "packet_id": packet_id,
            "date": date,
            "packet_index": packet_index,
            "packets_planned": planned,
            "generated_at": generated_at,
            "generated_by": GENERATED_BY,
            "packet_pdf_sha256": pc.sha256_file(packet_pdf),
            "schedule": schedule,
            "items": manifest_items,
        }
        pc.write_json(out_dir / "manifest.json", manifest)

        # Bundle for the tablet's SAF OneDrive import (spec 4.1): one
        # file to move instead of the whole tree. Written after the
        # manifest exists; the manifest is then rewritten carrying the
        # bundle's SHA-256/bytes (the bundle itself excludes both files,
        # so there is no self-reference). Total size is computed after,
        # so the 50 MB cap counts the bundle too.
        manifest["bundle"] = _write_bundle(out_dir)
        pc.write_json(out_dir / "manifest.json", manifest)
        log(f"bundle {BUNDLE_NAME}: {manifest['bundle']['bytes']} bytes, "
            f"sha256 {manifest['bundle']['sha256'][:12]}…")

        total_pages = sum(r.pages for r in rendered)
        total_bytes = pc.packet_total_size(out_dir)
        if total_bytes > max_bytes:
            log(f"WARNING: {packet_id} is {total_bytes} bytes, over the "
                f"{max_bytes}-byte cap (page images) — flagged, not hidden")
        log(f"built {packet_id}: {len(rendered)} items, {total_pages} pages, "
            f"{total_bytes} bytes, item0={item0_text is not None}")
        return BuildResult(packet_id, out_dir, [r.item_id for r in rendered],
                           total_pages, total_bytes, splits, deferred,
                           item0_text is not None)
    finally:
        shutil.rmtree(staging, ignore_errors=True)


# ---------------------------------------------------------------------------
# CLI

def load_config(path: Path) -> dict:
    config = pc.read_json(path)
    if "tabletpacket_root" not in config:
        raise BuildError("config is missing tabletpacket_root")
    return config


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="packet_build")
    parser.add_argument("--config", required=True)
    parser.add_argument("--spec", required=True,
                        help="JSON: {date, packet_index, schedule, items}")
    parser.add_argument("--yes", action="store_true",
                        help="the user has explicitly confirmed the scope")
    args = parser.parse_args(argv)
    config = load_config(Path(args.config))
    spec = pc.read_json(Path(args.spec))
    try:
        result = build_packet(
            config, date=spec["date"], packet_index=spec["packet_index"],
            item_specs=spec["items"], schedule=spec.get("schedule"),
            confirmed=args.yes)
    except ConfirmationRequired as exc:
        print(exc.proposal)
        answer = input("Type 'yes' to build exactly this packet: ").strip().lower()
        if answer not in ("yes", "y"):
            print("Not confirmed — nothing was built.")
            return 2
        result = build_packet(
            config, date=spec["date"], packet_index=spec["packet_index"],
            item_specs=spec["items"], schedule=spec.get("schedule"),
            confirmed=True)
    print(f"Built {result.packet_id}: {len(result.item_ids)} items, "
          f"{result.total_pages} pages, {result.total_bytes} bytes -> {result.folder}")
    for split in result.splits:
        print(f"  split: {split['item_id']} part {split['part']} of "
              f"{split['parts']}, continues in {split['continues_in_packet']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
```

### `Scripts\packet_common.py`

```python
"""Shared contract code for the paper-packet PC companion (spec section 8/9).

Stdlib-only. This module defines the on-disk contracts both PC scripts and
the tablet app interoperate through: manifest.json, meta.json, text extracts
with page markers and deterministic block IDs, trigger-line extraction, and
checksum helpers.

HARD RULES embodied here (spec 2.6, 7, 10):
  * No speech-recognition code exists anywhere in pc/ — this module only
    moves and verifies text that the tablet produced.
  * Audio in a return package is non-conforming: detected, reported, and
    never opened, copied, or filed by any code path in this package.
  * Extraction is literal only: a sentence becomes an action/decision/
    question entry only when it *begins* with the trigger phrase.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

# ---------------------------------------------------------------------------
# Contract constants (spec 8.3, 8.5; PC prompt "The contracts")

ITEM_TYPES = ("prd", "ticket", "email", "meeting", "data", "note")
NOTE_KINDS = (
    "voice_note",
    "closing_decision",
    "meeting_recording",
    "meeting_debrief",
    "quick_note",
)
NOTE_TYPES = ("voice", "text")
NOTE_STATUSES = ("ready", "sent", "confirmed", "recovered", "superseded")
TRANSCRIPTION_STATUSES = ("done", "pending", "failed", "not_applicable")

#: Extensions that make a return package non-conforming (spec 9.3 step 3).
#: Detection is by suffix only; the file is never opened.
AUDIO_EXTENSIONS = {
    ".m4a", ".aac", ".wav", ".mp3", ".opus", ".ogg", ".oga",
    ".flac", ".wma", ".aif", ".aiff", ".amr", ".3gp",
}

#: meta.json keys that must never appear: a return package carries no audio
#: reference of any kind (spec 8.5).
FORBIDDEN_META_KEYS = {
    "audio_file", "audio_filename", "audio_sha256", "audio_checksum",
    "audio_size", "audio_bytes", "include_audio", "audio",
}

PAGE_MARKER_RE = re.compile(r"^--- page (\d+) ---$")
BLOCK_MARKER_RE = re.compile(r"^\[\[block:(p\d+-b\d{3,})\]\]$")
NO_TEXT_LAYER_MARKER = "[[no-text-layer]]"

TRIGGER_PHRASES = {
    "action item": "action",
    "decision": "decision",
    "question": "question",
}
# Sentence-start trigger: literal phrase at the start of a sentence, matched
# case-insensitively, followed by a colon (spec 7.2).
_TRIGGER_RE = re.compile(
    r"(action item|decision|question)\s*:\s*", re.IGNORECASE
)
# Leading transcript annotations like "[00:00 · p.7]" or "[star 03:12]".
_ANNOTATION_RE = re.compile(r"^\[[^\]]*\]\s*")


# ---------------------------------------------------------------------------
# Small helpers

def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def now_iso() -> str:
    """Local ISO 8601 timestamp with offset (contract format, spec 8)."""
    return datetime.now().astimezone().isoformat(timespec="seconds")


def read_json(path: Path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path: Path, data) -> None:
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )


_SLUG_RE = re.compile(r"[^a-z0-9]+")


def slugify(text: str, fallback: str = "item") -> str:
    slug = _SLUG_RE.sub("-", text.lower()).strip("-")
    return slug or fallback


def is_audio_file(path: Path) -> bool:
    return Path(path).suffix.lower() in AUDIO_EXTENSIONS


def find_audio_files(folder: Path) -> list[Path]:
    """Audio files anywhere under *folder* (names only — never opened)."""
    folder = Path(folder)
    if not folder.is_dir():
        return []
    return sorted(p for p in folder.rglob("*") if p.is_file() and is_audio_file(p))


# ---------------------------------------------------------------------------
# Text extracts: page markers + deterministic block IDs (spec 8.3)

def block_id(page: int, index_on_page: int) -> str:
    """Deterministic block ID: p<page>-b<nnn>, 1-based, zero-padded."""
    return f"p{page}-b{index_on_page:03d}"


@dataclass
class Block:
    block_id: str
    page: int
    index_on_page: int
    text: str


@dataclass
class Extract:
    """A parsed text extract: ordered blocks grouped by page."""

    pages: dict[int, list[Block]] = field(default_factory=dict)
    no_text_layer: bool = False

    @property
    def page_count(self) -> int:
        return max(self.pages) if self.pages else 0

    def all_blocks(self) -> list[Block]:
        out: list[Block] = []
        for page in sorted(self.pages):
            out.extend(self.pages[page])
        return out

    def block_by_id(self, bid: str) -> Block | None:
        for block in self.all_blocks():
            if block.block_id == bid:
                return block
        return None


def build_extract(page_blocks: dict[int, list[str]]) -> str:
    """Serialise {page: [block texts]} into extract text.

    Deterministic: the same input always yields byte-identical output, so
    block IDs are stable across rebuilds of the same source (spec 8.3).
    """
    lines: list[str] = []
    for page in sorted(page_blocks):
        lines.append(f"--- page {page} ---")
        for i, text in enumerate(page_blocks[page], start=1):
            lines.append(f"[[block:{block_id(page, i)}]]")
            lines.append(text.strip())
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def no_text_layer_extract() -> str:
    return NO_TEXT_LAYER_MARKER + "\n"


def parse_extract(text: str) -> Extract:
    extract = Extract()
    if NO_TEXT_LAYER_MARKER in text:
        extract.no_text_layer = True
        return extract
    page = 0
    pending_id: str | None = None
    buf: list[str] = []

    def flush() -> None:
        nonlocal buf, pending_id
        if pending_id is not None and buf:
            m = re.match(r"p(\d+)-b(\d+)$", pending_id)
            pg = int(m.group(1)) if m else page
            idx = int(m.group(2)) if m else len(extract.pages.get(pg, [])) + 1
            extract.pages.setdefault(pg, []).append(
                Block(pending_id, pg, idx, "\n".join(buf).strip())
            )
        buf = []
        pending_id = None

    for raw in text.splitlines():
        line = raw.rstrip()
        pm = PAGE_MARKER_RE.match(line.strip())
        if pm:
            flush()
            page = int(pm.group(1))
            continue
        bm = BLOCK_MARKER_RE.match(line.strip())
        if bm:
            flush()
            pending_id = bm.group(1)
            continue
        if pending_id is not None:
            buf.append(line)
    flush()
    return extract


# ---------------------------------------------------------------------------
# Trigger-line extraction (spec 7.2 — literal, sentence-start only)

@dataclass
class Trigger:
    kind: str          # "action" | "decision" | "question"
    line: str          # the exact sentence, trigger phrase included
    text: str          # the sentence text after "Trigger:" (verbatim)


def _sentences(line: str) -> list[str]:
    """Split one transcript line into sentences (keeping terminators)."""
    parts = re.split(r"(?<=[.!?])\s+(?=[A-Z0-9\"“])", line.strip())
    return [p.strip() for p in parts if p.strip()]


def strip_transcript_header(text: str) -> str:
    """Remove the YAML-style front matter of a transcript.md (spec 10.5)."""
    if text.startswith("---"):
        end = text.find("\n---", 3)
        if end != -1:
            nl = text.find("\n", end + 1)
            return text[nl + 1:] if nl != -1 else ""
    return text


def extract_triggers(body: str) -> list[Trigger]:
    """Copy out sentences that *begin* with a literal trigger phrase.

    No fuzzy matching, no intent detection (spec 7.2). A trigger phrase in
    the middle of a sentence, or a plural ("Action items:"), does not match.
    """
    body = strip_transcript_header(body)
    out: list[Trigger] = []
    for raw_line in body.splitlines():
        line = raw_line.strip()
        # Strip leading navigation annotations: "[00:00 · p.7] ...".
        while True:
            m = _ANNOTATION_RE.match(line)
            if not m:
                break
            line = line[m.end():]
        for sentence in _sentences(line):
            m = _TRIGGER_RE.match(sentence)
            if m:
                kind = TRIGGER_PHRASES[m.group(1).lower()]
                out.append(
                    Trigger(kind=kind, line=sentence, text=sentence[m.end():].strip())
                )
    return out


# ---------------------------------------------------------------------------
# meta.json validation (spec 8.5)

def validate_meta(meta: dict) -> list[str]:
    """Return a list of conformance problems (empty = conforming)."""
    problems: list[str] = []
    for key in ("note_id", "packet_id", "item_id", "kind", "created_at"):
        if not meta.get(key):
            problems.append(f"meta.json missing required field: {key}")
    if meta.get("kind") and meta["kind"] not in NOTE_KINDS:
        problems.append(f"meta.json kind not in contract: {meta['kind']!r}")
    note_type = meta.get("note_type", "voice")
    if note_type not in NOTE_TYPES:
        problems.append(f"meta.json note_type not in contract: {note_type!r}")
    bad_keys = FORBIDDEN_META_KEYS & set(meta)
    if bad_keys:
        problems.append(
            "meta.json carries forbidden audio field(s): " + ", ".join(sorted(bad_keys))
        )
    anchor = meta.get("anchor")
    if anchor is not None:
        if not isinstance(anchor, dict) or anchor.get("type") not in ("text", "region"):
            problems.append("meta.json anchor.type must be 'text' or 'region'")
        elif anchor["type"] == "text":
            for key in ("page", "block_id", "anchor_quote"):
                if anchor.get(key) in (None, ""):
                    problems.append(f"text anchor missing {key} — never guess it")
        else:  # region
            region = anchor.get("region")
            if anchor.get("page") in (None, "") or not isinstance(region, dict) or \
                    any(k not in region for k in ("x", "y", "w", "h")):
                problems.append("region anchor needs page and region {x, y, w, h}")
    return problems


def final_body_name(meta: dict) -> str:
    """Body filename for a note package (spec 8.5)."""
    return "note.md" if meta.get("note_type") == "text" else "transcript.md"


# ---------------------------------------------------------------------------
# Manifest verification (spec 8.3; PC prompt SEND step)

@dataclass
class FileCheck:
    relpath: str
    ok: bool
    problem: str | None = None


@dataclass
class PacketVerification:
    packet_id: str | None
    checks: list[FileCheck] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.problems and all(c.ok for c in self.checks)


def _check_file(folder: Path, relpath: str, expected_sha: str | None,
                checks: list[FileCheck], problems: list[str]) -> None:
    path = folder / relpath
    if not path.is_file():
        checks.append(FileCheck(relpath, False, "missing"))
        problems.append(f"missing file: {relpath}")
        return
    if expected_sha:
        actual = sha256_file(path)
        if actual != expected_sha:
            checks.append(FileCheck(relpath, False, "checksum mismatch"))
            problems.append(f"checksum mismatch: {relpath}")
            return
    checks.append(FileCheck(relpath, True))


def verify_packet_folder(folder: Path) -> PacketVerification:
    """Verify every file named in manifest.json against its SHA-256."""
    folder = Path(folder)
    result = PacketVerification(packet_id=None)
    manifest_path = folder / "manifest.json"
    if not manifest_path.is_file():
        result.problems.append("manifest.json missing")
        return result
    try:
        manifest = read_json(manifest_path)
    except (ValueError, OSError) as exc:
        result.problems.append(f"manifest.json unreadable: {exc}")
        return result
    result.packet_id = manifest.get("packet_id")
    _check_file(folder, "packet.pdf", manifest.get("packet_pdf_sha256"),
                result.checks, result.problems)
    # The packet bundle (SAF one-tap import): a transport copy of this
    # folder for the tablet's OneDrive source. It is never part of the
    # packet contract itself — but when a manifest bundle entry exists
    # AND the bundle file is present, its SHA-256 is verified like any
    # other file. Absence is tolerated, never flagged: a folder that
    # came from unzipping the bundle legitimately has no bundle in it.
    bundle = manifest.get("bundle")
    if isinstance(bundle, dict) and bundle.get("file"):
        if (folder / bundle["file"]).is_file():
            _check_file(folder, bundle["file"], bundle.get("sha256"),
                        result.checks, result.problems)
    for item in manifest.get("items", []):
        _check_file(folder, item.get("file", ""), item.get("sha256"),
                    result.checks, result.problems)
        if item.get("text_extract_file"):
            _check_file(folder, item["text_extract_file"],
                        item.get("text_extract_sha256"),
                        result.checks, result.problems)
        images = item.get("page_images") or []
        if item.get("pages") and len(images) != int(item["pages"]):
            result.problems.append(
                f"item {item.get('item_id')}: page_images has {len(images)} "
                f"entries for {item['pages']} pages — incomplete packet"
            )
        for image in images:
            _check_file(folder, image.get("file", ""), image.get("sha256"),
                        result.checks, result.problems)
    return result


def packet_total_size(folder: Path) -> int:
    folder = Path(folder)
    return sum(p.stat().st_size for p in folder.rglob("*") if p.is_file())
```

### `Scripts\packet_receive.py`

```python
"""packet_receive — RECEIVE/READ/ACT side of the PC companion (spec 9.3).

Custody first: scan In/, reject non-conforming packages (any audio file —
spec 2.6: log it, never file/open/process it, leave it exactly in place),
skip duplicates, file complete packages unchanged into Archive/Filed/,
then present them verbatim (READ) and propose candidate tasks grounded
only in the user's own literal trigger lines (ACT). Nothing is executed
without the user's explicit confirmation; outward-facing (send-type)
tasks additionally require a second explicit yes on the exact final
content, and this script never dispatches a send itself — it produces the
approved final content and reports it as ready for the agent/user to send
through the normal work channel.

This module contains no speech-recognition code and never transcribes.
"""

from __future__ import annotations

import argparse
import shutil
import sys
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import packet_common as pc  # noqa: E402
from packet_build import load_unconfirmed_proposals  # noqa: E402

SEND_KEYWORDS = ("send", "email", "e-mail", "mail", "submit", "post", "book",
                 "schedule", "invite", "reply", "forward", "file a", "upload")


# ---------------------------------------------------------------------------
# Reports and candidates

@dataclass
class ReceiveReport:
    filed: list[dict] = field(default_factory=list)        # index entries
    duplicates: list[str] = field(default_factory=list)     # note_ids
    incomplete: list[dict] = field(default_factory=list)   # {folder, problems}
    audio_rejected: list[dict] = field(default_factory=list)  # {folder, files}
    annotated_filed: list[str] = field(default_factory=list)
    state_filed: list[str] = field(default_factory=list)

    def summary_line(self) -> str:
        return (f"filed {len(self.filed)}, duplicates skipped "
                f"{len(self.duplicates)}, incomplete {len(self.incomplete)}, "
                f"audio-rejected {len(self.audio_rejected)}")


@dataclass
class CandidateTask:
    number: int
    kind: str            # trigger kind: action | decision | question
    line: str            # the exact verbatim source line (trigger included)
    text: str            # the line after the trigger colon
    note_id: str
    item_id: str
    anchored: bool
    ambiguous: bool = False

    @property
    def is_send_type(self) -> bool:
        lowered = self.text.lower()
        return any(word in lowered for word in SEND_KEYWORDS)


@dataclass
class TaskResult:
    number: int
    status: str          # done | failed | not_sent | approved_not_dispatched
    detail: str


# ---------------------------------------------------------------------------
# Ingest

def _append_log(root: Path, message: str) -> None:
    log_path = Path(root) / "Logs" / "ingest-log.txt"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with open(log_path, "a", encoding="utf-8") as fh:
        fh.write(f"{pc.now_iso()} {message}\n")


def _filed_dir(root: Path) -> Path:
    return Path(root) / "Archive" / "Filed"


def load_filed_index(root: Path) -> list[dict]:
    path = _filed_dir(root) / "index.json"
    return pc.read_json(path) if path.is_file() else []


def _save_filed_index(root: Path, index: list[dict]) -> None:
    pc.write_json(_filed_dir(root) / "index.json", index)


def _package_problems(folder: Path) -> tuple[dict | None, list[str]]:
    meta_path = folder / "meta.json"
    if not meta_path.is_file():
        return None, ["meta.json missing"]
    try:
        meta = pc.read_json(meta_path)
    except (ValueError, OSError) as exc:
        return None, [f"meta.json unreadable: {exc}"]
    problems = pc.validate_meta(meta)
    body = folder / pc.final_body_name(meta)
    if not body.is_file():
        # A voice note may legitimately explain a missing transcript via
        # transcription_status; anything else is simply incomplete.
        status = meta.get("transcription_status")
        if not (pc.final_body_name(meta) == "transcript.md"
                and status in ("pending", "failed")):
            problems.append(f"{pc.final_body_name(meta)} missing")
    anchor = meta.get("anchor")
    if isinstance(anchor, dict) and anchor.get("type") == "text":
        # Prompt rule: an anchor without quote or location is incomplete;
        # flag exactly what is missing and never guess the span.
        for key in ("anchor_quote", "page", "block_id"):
            if anchor.get(key) in (None, ""):
                problems.append(f"anchor present but {key} missing")
    return meta, problems


def receive(root: Path, staging: Path | None = None) -> ReceiveReport:
    """File every conforming new return package found under In/ (+staging)."""
    root = Path(root)
    report = ReceiveReport()
    filed_root = _filed_dir(root)
    filed_root.mkdir(parents=True, exist_ok=True)
    index = load_filed_index(root)
    known_ids = {entry["note_id"] for entry in index}

    scan_roots = [root / "In"]
    if staging is not None:
        scan_roots.append(Path(staging))

    for scan_root in scan_roots:
        if not scan_root.is_dir():
            continue
        for child in sorted(scan_root.iterdir()):
            if child.name in ("_annotated", "_state") or not child.is_dir():
                continue
            audio = pc.find_audio_files(child)
            if audio:
                # Non-conforming (spec 2.6 / prompt Hard Constraint 3):
                # report it, touch nothing, leave the package in place.
                names = [str(p.relative_to(child)) for p in audio]
                report.audio_rejected.append(
                    {"folder": child.name, "files": names})
                _append_log(root, f"AUDIO REJECTED {child.name}: {names} — "
                                  "left in place, nothing filed")
                continue
            meta, problems = _package_problems(child)
            if meta is None or problems:
                report.incomplete.append(
                    {"folder": child.name, "problems": problems})
                _append_log(root, f"INCOMPLETE {child.name}: {problems}")
                continue
            if meta["note_id"] in known_ids:
                report.duplicates.append(meta["note_id"])
                _append_log(root, f"DUPLICATE {meta['note_id']} skipped")
                continue
            # File unchanged: byte-identical copy into Archive/Filed/, then
            # remove the original (move semantics, verified by the copy).
            dest = filed_root / child.name
            if dest.exists():
                report.duplicates.append(meta["note_id"])
                continue
            shutil.copytree(child, dest)
            body_text = (dest / pc.final_body_name(meta)).read_text(encoding="utf-8")
            edited = dest / "transcript_user_edited.md"
            final_text = (edited.read_text(encoding="utf-8") if edited.is_file()
                          else body_text)
            entry = {
                "note_id": meta["note_id"],
                "folder_name": child.name,
                "packet_id": meta.get("packet_id"),
                "item_id": meta.get("item_id"),
                "kind": meta.get("kind"),
                "note_type": meta.get("note_type", "voice"),
                "created_at": meta.get("created_at"),
                "anchor": meta.get("anchor"),
                "final_text": final_text,
                "triggers": [
                    {"kind": t.kind, "line": t.line, "text": t.text}
                    for t in pc.extract_triggers(final_text)
                ],
            }
            index.append(entry)
            known_ids.add(meta["note_id"])
            report.filed.append(entry)
            shutil.rmtree(child)
            _append_log(root, f"FILED {child.name} ({meta['note_id']})")

    # Annotated PDFs + state files arriving alongside the packages.
    for sub, attr, keep_original in (("_annotated", "annotated_filed", False),
                                     ("_state", "state_filed", True)):
        src_dir = root / "In" / sub
        if src_dir.is_dir():
            for f in sorted(src_dir.iterdir()):
                if not f.is_file():
                    continue
                dest_dir = filed_root / sub
                dest_dir.mkdir(parents=True, exist_ok=True)
                dest = dest_dir / f.name
                if not dest.exists():
                    shutil.copyfile(f, dest)
                    getattr(report, attr).append(f.name)
                    _append_log(root, f"FILED {sub}/{f.name}")
                if not keep_original:
                    f.unlink()

    _save_filed_index(root, index)
    _append_log(root, f"receive run: {report.summary_line()}")
    return report


# ---------------------------------------------------------------------------
# READ — verbatim presentation (no paraphrase anywhere; spec 9.3 step 7)

def present_returns(entries: list[dict]) -> str:
    """Render filed returns exactly as received, plus trigger-line lists."""
    out: list[str] = []
    for entry in sorted(entries, key=lambda e: e["created_at"] or ""):
        out.append(f"--- {entry['note_id']} · {entry['item_id']} · "
                   f"{entry['kind']} · {entry['created_at']}")
        body = pc.strip_transcript_header(entry["final_text"]).strip("\n")
        anchor = entry.get("anchor")
        if anchor:
            out.append("> " + (anchor.get("anchor_quote") or "").replace("\n", "\n> "))
            out.append("")
        out.append("> " + body.replace("\n", "\n> "))
        out.append("")
    triggers = [t for e in entries for t in e.get("triggers", [])]
    for kind, heading in (("action", "Actions"), ("decision", "Decisions"),
                          ("question", "Questions")):
        lines = [t["line"] for t in triggers if t["kind"] == kind]
        if lines:
            out.append(f"{heading}:")
            for line in lines:
                prefix = "[ ] " if kind == "action" else "- "
                out.append(f"{prefix}{line}")
            out.append("")
    return "\n".join(out).rstrip() + "\n"


# ---------------------------------------------------------------------------
# ACT — propose from verbatim trigger lines only; execute confirmed only.

_KIND_ORDER = {"action": 0, "decision": 1, "question": 2}


def propose_tasks(entries: list[dict]) -> list[CandidateTask]:
    """Candidate tasks grounded only in literal trigger lines.

    Order (spec 9.3 step 8 + PC prompt Step 6): action lines first, then
    decision lines, then question lines; within a kind, anchored notes in
    document order come before item-level notes in chronological order.
    Nothing is proposed from interpretation: a note with no trigger line
    grounds no task.
    """
    raw: list[CandidateTask] = []
    for entry in entries:
        for t in entry.get("triggers", []):
            raw.append(CandidateTask(
                number=0, kind=t["kind"], line=t["line"], text=t["text"],
                note_id=entry["note_id"], item_id=entry["item_id"],
                anchored=bool(entry.get("anchor")),
                ambiguous=len(t["text"].split()) < 3,
            ))

    def sort_key(task: CandidateTask) -> tuple:
        entry = next(e for e in entries if e["note_id"] == task.note_id)
        anchor = entry.get("anchor") or {}
        import re as _re
        m = _re.search(r"-b(\d+)$", str(anchor.get("block_id") or ""))
        doc_order = (int(anchor.get("page") or 0), int(m.group(1)) if m else 0)
        return (_KIND_ORDER[task.kind], 0 if task.anchored else 1,
                doc_order if task.anchored else (0, 0),
                entry["created_at"] or "")

    raw.sort(key=sort_key)
    for i, task in enumerate(raw, start=1):
        task.number = i
    return raw


def format_proposals(tasks: list[CandidateTask]) -> str:
    if not tasks:
        return "No candidate tasks — no trigger lines in these returns.\n"
    out = ["Candidate tasks (from your verbatim lines only):"]
    for task in tasks:
        note = " [ambiguous — needs your wording]" if task.ambiguous else ""
        kind = " [send-type: needs a second yes on exact content]" \
            if task.is_send_type else ""
        out.append(f"{task.number}. ({task.kind}, note {task.note_id}){kind}{note}")
        out.append(f'   Source: "{task.line}"')
    out.append("Which should I perform — all, some by number, or none?")
    return "\n".join(out) + "\n"


def save_unconfirmed(root: Path, tasks: list[CandidateTask],
                     confirmed_numbers: set[int]) -> list[dict]:
    """Persist unconfirmed proposals for the next packet's item 0."""
    existing = load_unconfirmed_proposals(root)
    seen = {(p["note_id"], p["line"]) for p in existing}
    for task in tasks:
        if task.number in confirmed_numbers:
            continue
        key = (task.note_id, task.line)
        if key not in seen:
            existing.append({
                "note_id": task.note_id, "item_id": task.item_id,
                "kind": task.kind, "line": task.line, "text": task.text,
                "proposed_on": pc.now_iso(),
            })
            seen.add(key)
    pc.write_json(_filed_dir(root) / "unconfirmed_proposals.json", existing)
    return existing


def drop_confirmed_proposals(root: Path, tasks: list[CandidateTask],
                             confirmed_numbers: set[int]) -> None:
    """Remove proposals the user has now confirmed from the carry-forward."""
    done = {(t.note_id, t.line) for t in tasks if t.number in confirmed_numbers}
    existing = [p for p in load_unconfirmed_proposals(root)
                if (p["note_id"], p["line"]) not in done]
    pc.write_json(_filed_dir(root) / "unconfirmed_proposals.json", existing)


class FileTaskExecutor:
    """Executes confirmed file-level tasks on this PC.

    A file-level task produces a work artifact: a Markdown file in the
    work output folder containing the verbatim source line and, where the
    confirmer supplied final content (the prompt's narrow exception: the
    exact final content of an explicitly confirmed task), that content.
    Send-type tasks are never dispatched by this script.
    """

    def __init__(self, work_dir: Path):
        self.work_dir = Path(work_dir)
        self.work_dir.mkdir(parents=True, exist_ok=True)

    def execute(self, task: CandidateTask, final_content: str | None) -> TaskResult:
        dest = self.work_dir / f"{task.note_id}-task{task.number}.md"
        body = [f"Source (verbatim): {task.line}", ""]
        if final_content:
            body += ["Final content (user-confirmed):", "", final_content]
        dest.write_text("\n".join(body) + "\n", encoding="utf-8")
        return TaskResult(task.number, "done", f"wrote {dest}")


def execute_tasks(tasks: list[CandidateTask], confirmed_numbers: set[int],
                  executor: FileTaskExecutor, *,
                  content_provider=None,
                  send_confirmer=None) -> list[TaskResult]:
    """Execute exactly the confirmed tasks; report each result.

    content_provider(task) -> str | None supplies the exact final content
    for a task (drafted only for a confirmed task, per the prompt's narrow
    exception). For send-type tasks, send_confirmer(task, content) must
    return True after the user sees the exact content; this function never
    dispatches a send — an approved send is reported
    'approved_not_dispatched' for the agent/user to send via the normal
    work channel.
    """
    results: list[TaskResult] = []
    for task in tasks:
        if task.number not in confirmed_numbers:
            continue
        content = content_provider(task) if content_provider else None
        if task.is_send_type:
            if send_confirmer is None or not send_confirmer(task, content or ""):
                results.append(TaskResult(
                    task.number, "not_sent",
                    "send-type task: no second explicit yes on exact content"))
                continue
            results.append(TaskResult(
                task.number, "approved_not_dispatched",
                "exact content approved by user; dispatch happens through "
                "the normal work channel, not this script"))
            continue
        results.append(executor.execute(task, content))
    return results


# ---------------------------------------------------------------------------
# CLI

def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="packet_receive")
    parser.add_argument("--root", required=True, help="TabletPacket root")
    parser.add_argument("--staging", help="extra folder to scan (USB staging)")
    parser.add_argument("--work-dir", help="where confirmed file tasks write "
                                           "(default: <root>/Archive/TaskOutputs)")
    args = parser.parse_args(argv)
    root = Path(args.root)
    report = receive(root, Path(args.staging) if args.staging else None)
    print(report.summary_line())
    for rej in report.audio_rejected:
        print(f"UNEXPECTED AUDIO in {rej['folder']}: {rej['files']} — "
              "left in place, not filed (returns are text only).")
    for inc in report.incomplete:
        print(f"INCOMPLETE {inc['folder']}: {inc['problems']}")
    if report.filed:
        print(present_returns(report.filed))
        tasks = propose_tasks(report.filed)
        print(format_proposals(tasks))
        save_unconfirmed(root, tasks, confirmed_numbers=set())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
```

## Prompt — copy to here

---

## Using it

- Paste the prompt at the start of a session. On the first run the agent asks the three setup questions, creates the folder trees, and saves its config; after that it reads the config and goes straight to asking what belongs in the next packet.
- **"build the next packet"** doesn't build immediately — it starts the scope-confirmation questions, shows the proposed item list (titles, in order), and builds only after you confirm.
- **"check for returns"** runs an intake: the agent reads everything that came back (plus anything you hand it alongside), files it, then lays out what your notes are asking for and asks clarifying questions. Nothing gets changed or done until you've answered; then it does the confirmed follow-ups and reports on each.
