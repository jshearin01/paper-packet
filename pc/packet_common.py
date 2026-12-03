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
#: Real block geometry, emitted by build_extract when the builder knows
#: it (v1.9.23): fractions of the rendered page image
#: (x0, y0, x1, y1), 4 decimals, on the line after the block marker.
BBOX_MARKER_RE = re.compile(
    r"^\[\[bbox:([0-9.]+),([0-9.]+),([0-9.]+),([0-9.]+)\]\]$")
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
    # Real geometry when known (fractions of the rendered page image),
    # else None — the tablet then falls back to estimated bands.
    bbox: tuple[float, float, float, float] | None = None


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


def build_extract(
    page_blocks: dict[int, list[str]],
    page_bboxes: dict[int, list[tuple[float, float, float, float] | None]] | None = None,
) -> str:
    """Serialise {page: [block texts]} into extract text.

    Deterministic: the same input always yields byte-identical output, so
    block IDs are stable across rebuilds of the same source (spec 8.3).
    When page_bboxes carries a bbox for a block, a [[bbox:...]] line
    follows its block marker (v1.9.23) so the tablet can hit-test taps
    against real geometry instead of estimated bands.
    """
    lines: list[str] = []
    for page in sorted(page_blocks):
        boxes = (page_bboxes or {}).get(page, [])
        for i, text in enumerate(page_blocks[page], start=1):
            lines.append(f"[[block:{block_id(page, i)}]]")
            box = boxes[i - 1] if i - 1 < len(boxes) else None
            if box is not None:
                lines.append(
                    "[[bbox:{:.4f},{:.4f},{:.4f},{:.4f}]]".format(*box)
                )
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
    pending_bbox: tuple[float, float, float, float] | None = None
    buf: list[str] = []

    def flush() -> None:
        nonlocal buf, pending_id, pending_bbox
        if pending_id is not None and buf:
            m = re.match(r"p(\d+)-b(\d+)$", pending_id)
            pg = int(m.group(1)) if m else page
            idx = int(m.group(2)) if m else len(extract.pages.get(pg, [])) + 1
            extract.pages.setdefault(pg, []).append(
                Block(pending_id, pg, idx, "\n".join(buf).strip(),
                      pending_bbox)
            )
        buf = []
        pending_id = None
        pending_bbox = None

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
        xm = BBOX_MARKER_RE.match(line.strip())
        if xm and pending_id is not None:
            pending_bbox = tuple(float(xm.group(i)) for i in (1, 2, 3, 4))  # type: ignore[assignment]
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
