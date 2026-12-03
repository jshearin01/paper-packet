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
import zipfile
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


def _extract_return_zips(root: Path, scan_root: Path) -> None:
    """Unzip *.zip return files found in a scan root, in place.

    The tablet's Downloads export (spec 4.1, v1.9.10) saves ready
    returns as one zip per packet; the PC files it the same way as a
    folder tree, so the zip is extracted here and the normal loop below
    files the packages. Members are validated before extraction (no
    absolute paths, no ``..`` escapes) and a zip whose top-level
    package folder already exists is left in place and reported, never
    merged over. The zip is deleted only after a successful
    extraction; unreadable or unsafe zips are left in place and
    logged. ``_annotated``/``_state`` trees merge by design (they
    accumulate across packets, as the direct folder flow already does).
    """
    for zf_path in sorted(scan_root.glob("*.zip")):
        try:
            with zipfile.ZipFile(zf_path) as zf:
                members = [m for m in zf.namelist()
                           if m and not m.endswith("/")]
                bad = [m for m in members
                       if Path(m).is_absolute() or ".." in Path(m).parts]
                if bad:
                    _append_log(root, f"ZIP REJECTED {zf_path.name}: "
                                f"unsafe entries {bad} — left in place")
                    continue
                tops = {Path(m).parts[0] for m in members}
                clash = [t for t in tops
                         if t not in ("_annotated", "_state")
                         and (scan_root / t).exists()]
                if clash:
                    _append_log(root, f"ZIP SKIPPED {zf_path.name}: "
                                f"{clash} already present in In/ — "
                                "left in place")
                    continue
                zf.extractall(scan_root)
        except zipfile.BadZipFile:
            _append_log(root, f"ZIP REJECTED {zf_path.name}: not a "
                        "readable zip — left in place")
            continue
        zf_path.unlink()
        _append_log(root, f"ZIP EXTRACTED {zf_path.name}")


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
        _extract_return_zips(root, scan_root)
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
