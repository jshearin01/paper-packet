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
    # Real block geometry parallel to page_blocks (v1.9.23): per page, one
    # bbox per block, fractions of the rendered PNG. Empty for generated
    # text items and for PDFs built without PyMuPDF — the tablet then
    # falls back to estimated bands.
    page_bboxes: dict[int, list[tuple[float, float, float, float] | None]] = field(default_factory=dict)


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


def _pdf_blocks_fitz(
    pdf_path: Path,
) -> tuple[dict[int, list[str]], dict[int, list[tuple[float, float, float, float] | None]]]:
    """Extract per-page paragraph blocks in deterministic reading order.

    Returns (texts, bboxes): bboxes are fractions of the RENDERED page
    image, using the same fit-inside-1920x1200 zoom as _render_page_images
    (v1.9.23) so the tablet can map taps to true block positions.
    """
    doc = fitz.open(str(pdf_path))
    pages: dict[int, list[str]] = {}
    bboxes: dict[int, list[tuple[float, float, float, float] | None]] = {}
    for i, page in enumerate(doc, start=1):
        raw = [b for b in page.get_text("blocks") if b[6] == 0 and b[4].strip()]
        raw.sort(key=lambda b: (round(b[1] / 8.0), b[0]))
        pages[i] = [re.sub(r"\s+", " ", b[4]).strip() for b in raw]
        rect = page.rect
        zoom = min(IMG_MAX_W / rect.width, IMG_MAX_H / rect.height)
        png_w = round(rect.width * zoom)
        png_h = round(rect.height * zoom)
        boxes = []
        for b in raw:
            x0 = min(1.0, max(0.0, b[0] * zoom / png_w))
            y0 = min(1.0, max(0.0, b[1] * zoom / png_h))
            x1 = min(1.0, max(0.0, b[2] * zoom / png_w))
            y1 = min(1.0, max(0.0, b[3] * zoom / png_h))
            boxes.append((x0, y0, x1, y1))
        bboxes[i] = boxes
    doc.close()
    return pages, bboxes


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
            page_blocks, page_bboxes = _pdf_blocks_fitz(src)
            has_text = any(page_blocks.values())
            shutil.copyfile(src, out_pdf)
            return _with_part(spec, RenderedItem(
                item_id, title, item_type, source_label, out_pdf,
                page_blocks if has_text else {},
                len(page_blocks) or _pdf_page_count(src),
                carried_over=bool(spec.get("carried_over")),
                has_text_layer=has_text,
                page_bboxes=page_bboxes if has_text else {}))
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
            big.page_bboxes = {p: b for p, b in big.page_bboxes.items() if p <= keep}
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
                extract_text = pc.build_extract(
                    item.page_blocks, item.page_bboxes)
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
