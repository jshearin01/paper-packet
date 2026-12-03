"""PC companion tests (spec sections 8, 9; AT-08/16/38/39 analogues).

Run:  python -m pytest pc/tests -v
Requires the optional extras for full build coverage: PyMuPDF (pip install
pymupdf). Contract-level tests in packet_common run without it.
"""

import hashlib
import json
import shutil
import sys
import zipfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import packet_common as pc  # noqa: E402
import packet_build as pb  # noqa: E402
import packet_receive as pr  # noqa: E402

fitz = pytest.importorskip("fitz", reason="PyMuPDF extra not installed")


# --------------------------------------------------------------------------
# Fixtures

TRANSCRIPT = """---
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
Decision: hold the launch until the freeze calendar is confirmed.
Question: who owns the December freeze calendar?
Please action item this when you can.
Action items: the plural form is not a trigger.
We should probably send the report soon.
"""

META = {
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
        "anchor_quote": "Rollout begins in the first week of December for all regions.",
    },
    "created_at": "2026-10-21T09:42:00-04:00",
    "duration_sec": 48,
    "start_page": 7,
    "page_markers": [{"t_sec": 0, "page": 7}, {"t_sec": 31, "page": 8}],
    "star_markers_sec": [],
    "triggers": [],
    "status": "ready",
    "engine": "sherpa-onnx-parakeet-tdt-0.6b-v3-int8",
    "transcription_status": "done",
    "supersedes_note_id": None,
}


@pytest.fixture()
def root(tmp_path):
    for d in ("Out", "In", "Archive", "Logs"):
        (tmp_path / d).mkdir(parents=True)
    return tmp_path


@pytest.fixture()
def config(root):
    return {
        "tabletpacket_root": str(root),
        "packets_planned_per_day": 3,
        "caps": {"max_pages": 100, "max_bytes": 50 * 1024 * 1024},
    }


def make_note_package(in_dir: Path, meta=None, transcript=TRANSCRIPT,
                      folder="2026-10-21_0942_example-doc", extra=None):
    pkg = in_dir / folder
    pkg.mkdir(parents=True)
    (pkg / "meta.json").write_text(json.dumps(meta or META, indent=2),
                                   encoding="utf-8")
    if transcript is not None:
        (pkg / "transcript.md").write_text(transcript, encoding="utf-8")
    for name, content in (extra or {}).items():
        (pkg / name).write_bytes(content)
    return pkg


def long_text_source(tmp_path: Path) -> Path:
    sentence = "The rollout plan covers every region in the December window. "
    paragraphs = [sentence * 70, sentence * 70, sentence * 70]
    src = tmp_path / "big.txt"
    src.write_text("\n\n".join(paragraphs), encoding="utf-8")
    return src


# --------------------------------------------------------------------------
# packet_common: triggers, blocks, meta

def test_trigger_extraction_is_literal_only():
    triggers = pc.extract_triggers(TRANSCRIPT)
    assert [t.kind for t in triggers] == ["action", "decision", "question"]
    assert triggers[0].line.startswith("Action item:")
    assert triggers[0].text == ("ask Priya for the actual freeze calendar "
                                "before I approve this.")
    lines = " ".join(t.line for t in triggers)
    assert "Please action item" not in lines       # mid-sentence: no match
    assert "plural" not in lines                   # "Action items:": no match
    assert "send the report" not in lines          # sounds actionable: no


def test_block_ids_deterministic():
    blocks = {1: ["First paragraph.", "Second paragraph."],
              2: ["Third paragraph."]}
    a = pc.build_extract(blocks)
    b = pc.build_extract(blocks)
    assert a == b
    assert "[[block:p1-b001]]" in a and "[[block:p1-b002]]" in a
    assert "[[block:p2-b001]]" in a
    parsed = pc.parse_extract(a)
    assert parsed.block_by_id("p1-b002").text == "Second paragraph."
    assert parsed.page_count == 2


def test_build_extract_emits_bboxes_and_parse_roundtrips():
    blocks = {1: ["First paragraph.", "Second paragraph."]}
    boxes = {1: [(0.1, 0.05, 0.9, 0.2), None]}
    text = pc.build_extract(blocks, boxes)
    assert "[[bbox:0.1000,0.0500,0.9000,0.2000]]" in text
    # The block without a bbox gets no bbox line.
    assert text.count("[[bbox:") == 1
    parsed = pc.parse_extract(text)
    first = parsed.block_by_id("p1-b001")
    second = parsed.block_by_id("p1-b002")
    assert first.bbox == (0.1, 0.05, 0.9, 0.2)
    assert second.bbox is None
    # No bboxes at all: output identical to the old shape.
    assert pc.build_extract(blocks) == pc.build_extract(blocks, None)
    assert pc.build_extract(blocks).count("[[bbox:") == 0


def test_pdf_blocks_fitz_bboxes_normalized_to_rendered_image():
    import tempfile

    with tempfile.TemporaryDirectory() as td:
        pdf = Path(td) / "doc.pdf"
        doc = fitz.open()
        page = doc.new_page(width=612, height=792)
        page.insert_text((54, 100), "Top paragraph here.")
        page.insert_text((54, 700), "Bottom paragraph here.")
        doc.save(str(pdf))
        doc.close()
        pages, boxes = pb._pdf_blocks_fitz(pdf)
        assert sorted(pages) == [1]
        assert len(pages[1]) == 2 and len(boxes[1]) == 2
        for box in boxes[1]:
            assert box is not None
            assert all(0.0 <= v <= 1.0 for v in box)
            assert box[0] < box[2] and box[1] < box[3]
        # Reading order is top first, and the top block sits above the
        # bottom block in image fractions.
        assert boxes[1][0][1] < boxes[1][1][1]
        assert boxes[1][0][3] < boxes[1][1][1]


def test_meta_validation_flags_audio_fields_and_bad_anchor():
    bad = dict(META, audio_file="voice.m4a")
    assert any("audio" in p for p in pc.validate_meta(bad))
    bad_anchor = json.loads(json.dumps(META))
    del bad_anchor["anchor"]["anchor_quote"]
    assert any("anchor_quote" in p for p in pc.validate_meta(bad_anchor))
    assert pc.validate_meta(META) == []


# --------------------------------------------------------------------------
# packet_build: CONFIRM gate, manifest/checksum round-trip, determinism

def test_confirm_gate_refuses_without_yes(root, config, tmp_path):
    src = tmp_path / "note.txt"
    src.write_text("Hello packet world.\n", encoding="utf-8")
    specs = [{"title": "Note", "type": "note", "source": "Test",
              "path": str(src)}]
    with pytest.raises(pb.ConfirmationRequired) as exc:
        pb.build_packet(config, date="2026-10-21", packet_index=1,
                        item_specs=specs, confirmed=False)
    assert "Note" in exc.value.proposal          # proposal lists titles
    assert not (root / "Out" / "2026-10-21_p1").exists()  # nothing built


def test_manifest_checksum_roundtrip(root, config, tmp_path):
    src = tmp_path / "prd.txt"
    src.write_text("Onboarding revamp plan.\n\nSecond paragraph here.\n",
                   encoding="utf-8")
    result = pb.build_packet(
        config, date="2026-10-21", packet_index=1,
        item_specs=[{"title": "PRD: Onboarding", "type": "prd",
                     "source": "SharePoint", "path": str(src)}],
        schedule=[{"event_id": "cal-001", "title": "Example Doc: Pricing review",
                   "start": "2026-10-21T11:00:00-04:00",
                   "end": "2026-10-21T11:30:00-04:00",
                   "location": "Video call", "item_id": None,
                   "agenda_file": None}],
        confirmed=True)
    verification = pc.verify_packet_folder(result.folder)
    assert verification.ok, verification.problems
    manifest = pc.read_json(result.folder / "manifest.json")
    item = manifest["items"][0]
    # Independent recomputation of every checksum class.
    assert item["sha256"] == hashlib.sha256(
        (result.folder / item["file"]).read_bytes()).hexdigest()
    assert item["text_extract_sha256"] == hashlib.sha256(
        (result.folder / item["text_extract_file"]).read_bytes()).hexdigest()
    assert manifest["packet_pdf_sha256"] == hashlib.sha256(
        (result.folder / "packet.pdf").read_bytes()).hexdigest()
    assert len(item["page_images"]) == item["pages"] >= 1
    for image in item["page_images"]:
        assert image["sha256"] == hashlib.sha256(
            (result.folder / image["file"]).read_bytes()).hexdigest()


def test_extract_block_ids_stable_across_builds(root, config, tmp_path):
    src = tmp_path / "doc.txt"
    src.write_text("Alpha paragraph.\n\nBeta paragraph.\n\nGamma.\n",
                   encoding="utf-8")
    spec = [{"title": "Doc", "type": "note", "source": "Test",
             "path": str(src)}]
    r1 = pb.build_packet(config, date="2026-10-21", packet_index=1,
                         item_specs=spec, confirmed=True)
    r2 = pb.build_packet(config, date="2026-10-21", packet_index=2,
                         item_specs=spec, confirmed=True)
    e1 = (r1.folder / "text" / "doc.txt").read_text(encoding="utf-8")
    e2 = (r2.folder / "text" / "doc.txt").read_text(encoding="utf-8")
    assert e1 == e2
    assert "[[block:p1-b001]]" in e1


def test_caps_split_across_packets(root, config, tmp_path):
    config["caps"]["max_pages"] = 2
    src = long_text_source(tmp_path)
    result = pb.build_packet(
        config, date="2026-10-21", packet_index=1,
        item_specs=[{"title": "Big", "type": "data", "source": "Test",
                     "item_id": "big", "path": str(src)}], confirmed=True)
    manifest = pc.read_json(result.folder / "manifest.json")
    item = manifest["items"][0]
    assert item["pages"] == 2
    assert item["split"]["part"] == 1
    assert item["split"]["parts"] == 2
    assert item["split"]["continues_in_packet"] == "2026-10-21_p2"
    assert result.deferred and Path(result.deferred[0]["staged_pdf"]).is_file()
    # The continuation builds as part 2 with the same item_id.
    config["caps"]["max_pages"] = 100
    r2 = pb.build_packet(
        config, date="2026-10-21", packet_index=2,
        item_specs=[{"title": "Big", "type": "data", "source": "Test",
                     "item_id": "big",
                     "path": result.deferred[0]["staged_pdf"],
                     "part": 2, "parts": 2,
                     "started_in_packet": "2026-10-21_p1"}], confirmed=True)
    m2 = pc.read_json(r2.folder / "manifest.json")
    # Item 0 may precede it; find the big item.
    big2 = next(i for i in m2["items"] if i["item_id"] == "big")
    assert big2["split"]["part"] == 2
    assert big2["split"]["started_in_packet"] == "2026-10-21_p1"
    assert big2["pages"] == 1


# --------------------------------------------------------------------------
# Item 0 assembly

def test_item0_assembly_verbatim_anchored_and_proposals(root, config, tmp_path):
    filed_dir = root / "Archive" / "Filed"
    entry = {
        "note_id": META["note_id"], "folder_name": "pkg",
        "packet_id": "2026-10-21_p1", "item_id": "example-doc",
        "kind": "voice_note", "note_type": "voice",
        "created_at": META["created_at"], "anchor": META["anchor"],
        "final_text": TRANSCRIPT,
        "triggers": [{"kind": t.kind, "line": t.line, "text": t.text}
                     for t in pc.extract_triggers(TRANSCRIPT)],
    }
    pc.write_json(filed_dir / "index.json", [entry])
    pc.write_json(filed_dir / "unconfirmed_proposals.json", [{
        "note_id": "n-20261021-0800-01", "item_id": "example-eco",
        "kind": "action",
        "line": "Action item: book the vendor review for Thursday",
        "text": "book the vendor review for Thursday",
        "proposed_on": "2026-10-21T08:05:00-04:00",
    }])
    src = tmp_path / "x.txt"
    src.write_text("Filler item.\n", encoding="utf-8")
    result = pb.build_packet(
        config, date="2026-10-21", packet_index=2,
        item_specs=[{"title": "X", "type": "note", "source": "Test",
                     "path": str(src)}], confirmed=True)
    assert result.item0_included
    item0 = (result.folder / "text" / "notes-last-block.txt").read_text(
        encoding="utf-8")
    # Anchor quote appears, before the note body (document-order framing).
    quote_at = item0.index("Rollout begins in the first week of December")
    body_at = item0.index("rollout dates don't account for the freeze")
    assert quote_at < body_at
    # Verbatim trigger lines, decision line, checkbox, labelled proposals.
    assert "Action item: ask Priya for the actual freeze calendar" in item0
    assert "Decision: hold the launch" in item0
    assert "[ ] Action item: ask Priya" in item0
    assert "Unconfirmed proposals — not yet confirmed" in item0
    assert "Action item: book the vendor review for Thursday" in item0


def test_item0_omitted_when_nothing_to_carry(root, config, tmp_path):
    src = tmp_path / "x.txt"
    src.write_text("Only item.\n", encoding="utf-8")
    result = pb.build_packet(
        config, date="2026-10-21", packet_index=2,
        item_specs=[{"title": "X", "type": "note", "source": "Test",
                     "path": str(src)}], confirmed=True)
    assert not result.item0_included
    manifest = pc.read_json(result.folder / "manifest.json")
    assert all(i["item_id"] != "notes-last-block" for i in manifest["items"])


# --------------------------------------------------------------------------
# packet_receive: conformance, filing, duplicates, ACT

def test_audio_in_return_is_rejected_and_untouched(root):
    pkg = make_note_package(root / "In", extra={"voice.mp3": b"ID3-fake"})
    report = pr.receive(root)
    assert len(report.audio_rejected) == 1
    assert report.audio_rejected[0]["files"] == ["voice.mp3"]
    assert report.filed == []
    assert pkg.is_dir() and (pkg / "voice.mp3").is_file()  # left in place
    assert not (root / "Archive" / "Filed" / pkg.name).exists()


def test_incomplete_package_left_in_place(root):
    pkg = make_note_package(root / "In", transcript=None)
    report = pr.receive(root)
    assert len(report.incomplete) == 1
    assert pkg.is_dir()
    assert report.filed == []


def test_filing_verbatim_and_duplicate_skip(root):
    make_note_package(root / "In")
    report = pr.receive(root)
    assert len(report.filed) == 1
    filed_pkg = root / "Archive" / "Filed" / "2026-10-21_0942_example-doc"
    assert (filed_pkg / "transcript.md").read_text(
        encoding="utf-8") == TRANSCRIPT  # byte-identical filing
    assert not (root / "In" / "2026-10-21_0942_example-doc").exists()
    # Same note again -> duplicate, never filed twice.
    make_note_package(root / "In")
    report2 = pr.receive(root)
    assert report2.duplicates == [META["note_id"]]
    assert report2.filed == []


def test_return_zip_is_extracted_and_filed(root):
    pkg = make_note_package(root / "In")
    zf_path = root / "In" / "2026-10-21_p1_return.zip"
    with zipfile.ZipFile(zf_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for f in sorted(pkg.rglob("*")):
            if f.is_file():
                zf.write(f, (pkg.name / f.relative_to(pkg)).as_posix())
    shutil.rmtree(pkg)
    report = pr.receive(root)
    assert len(report.filed) == 1
    assert not zf_path.exists()
    assert not (root / "In" / pkg.name).exists()
    assert (root / "Archive" / "Filed" / pkg.name / "transcript.md").exists()


def test_return_zip_with_unsafe_entry_is_left_in_place(root):
    zf_path = root / "In" / "evil.zip"
    with zipfile.ZipFile(zf_path, "w") as zf:
        zf.writestr("../escape.txt", "nope")
    report = pr.receive(root)
    assert report.filed == []
    assert zf_path.exists()


def test_read_presentation_is_verbatim_with_anchor(root):
    make_note_package(root / "In")
    report = pr.receive(root)
    text = pr.present_returns(report.filed)
    assert "Rollout begins in the first week of December for all regions." in text
    assert "The rollout dates don't account for the freeze in December." in text
    assert "[ ] Action item: ask Priya" in text
    assert text.index("Rollout begins") < text.index("rollout dates don't")


def test_act_proposals_order_and_execution_rules(root, tmp_path):
    make_note_package(root / "In")
    report = pr.receive(root)
    tasks = pr.propose_tasks(report.filed)
    assert [t.kind for t in tasks] == ["action", "decision", "question"]
    assert tasks[0].line.startswith("Action item:")
    executor = pr.FileTaskExecutor(tmp_path / "work")
    results = pr.execute_tasks(tasks, {1}, executor)
    assert [r.status for r in results] == ["done"]
    out_file = tmp_path / "work" / f"{META['note_id']}-task1.md"
    assert "ask Priya for the actual freeze calendar" in out_file.read_text(
        encoding="utf-8")
    # Unconfirmed proposals persist for item 0, confirmed ones do not.
    saved = pr.save_unconfirmed(root, tasks, confirmed_numbers={1})
    assert len(saved) == 2
    assert all(p["line"].startswith(("Decision:", "Question:")) for p in saved)


def test_send_type_task_needs_second_yes_and_never_dispatches(root, tmp_path):
    meta = dict(META, note_id="n-20261021-1000-01")
    transcript = ("Action item: send the freeze dates to Priya today.\n")
    make_note_package(root / "In", meta=meta, transcript=transcript,
                      folder="2026-10-21_1000_example-doc")
    report = pr.receive(root)
    tasks = pr.propose_tasks(report.filed)
    assert len(tasks) == 1 and tasks[0].is_send_type
    executor = pr.FileTaskExecutor(tmp_path / "work")
    refused = pr.execute_tasks(tasks, {1}, executor)
    assert refused[0].status == "not_sent"          # no confirmer -> no send
    approved = pr.execute_tasks(
        tasks, {1}, executor,
        content_provider=lambda t: "Freeze dates: Dec 8-19.",
        send_confirmer=lambda t, content: True)
    assert approved[0].status == "approved_not_dispatched"


# --------------------------------------------------------------------------
# AT-16 analogue: no speech-recognition code anywhere in pc/

def test_no_speech_recognition_code_in_pc():
    import ast
    forbidden = {"speech_recognition", "whisper", "openai_whisper", "vosk",
                 "deepspeech", "parakeet", "sherpa_onnx", "torch", "librosa"}
    pc_dir = Path(__file__).resolve().parents[1]
    for py in pc_dir.glob("*.py"):
        tree = ast.parse(py.read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                names = [a.name.split(".")[0] for a in node.names]
            elif isinstance(node, ast.ImportFrom):
                names = [(node.module or "").split(".")[0]]
            else:
                continue
            assert not (set(names) & forbidden), f"{py.name} imports {names}"


# --------------------------------------------------------------------------
# SAF bundle (spec 4.1): the packet_bundle.zip the tablet's OneDrive
# source downloads — build records it, unzipping reproduces the folder,
# verification covers it, receive tolerates it.

def _build_bundle_packet(root, config, tmp_path):
    src = tmp_path / "bundle-src.txt"
    src.write_text("Bundle round-trip source.\n\nSecond paragraph.\n",
                   encoding="utf-8")
    return pb.build_packet(
        config, date="2026-10-21", packet_index=1,
        item_specs=[{"title": "Bundle doc", "type": "note",
                     "source": "Test", "path": str(src)}],
        confirmed=True)


def test_bundle_written_and_recorded_in_manifest(root, config, tmp_path):
    result = _build_bundle_packet(root, config, tmp_path)
    bundle_path = result.folder / "packet_bundle.zip"
    assert bundle_path.is_file()
    manifest = pc.read_json(result.folder / "manifest.json")
    bundle = manifest["bundle"]
    assert bundle["file"] == "packet_bundle.zip"
    assert bundle["bytes"] == bundle_path.stat().st_size
    assert bundle["sha256"] == hashlib.sha256(
        bundle_path.read_bytes()).hexdigest()
    with zipfile.ZipFile(bundle_path) as zf:
        names = zf.namelist()
    # No self-reference: neither the bundle nor the manifest is inside.
    assert "packet_bundle.zip" not in names
    assert "manifest.json" not in names
    assert "packet.pdf" in names
    assert any(n.startswith("items/") and n.endswith(".pdf") for n in names)
    assert any(n.startswith("text/") for n in names)
    assert any(n.startswith("pages/") for n in names)


def test_bundle_unzip_reproduces_packet_folder(root, config, tmp_path):
    result = _build_bundle_packet(root, config, tmp_path)
    dest = tmp_path / "unzipped"
    with zipfile.ZipFile(result.folder / "packet_bundle.zip") as zf:
        zf.extractall(dest)
    # manifest.json ships alongside the bundle, never inside it.
    shutil.copyfile(result.folder / "manifest.json", dest / "manifest.json")

    def tree(d):
        return {p.relative_to(d).as_posix(): p.read_bytes()
                for p in d.rglob("*") if p.is_file()}

    expected = {k: v for k, v in tree(result.folder).items()
                if k != "packet_bundle.zip"}
    assert tree(dest) == expected
    verification = pc.verify_packet_folder(dest)
    assert verification.ok, verification.problems


def test_verify_flags_corrupted_bundle(root, config, tmp_path):
    result = _build_bundle_packet(root, config, tmp_path)
    assert pc.verify_packet_folder(result.folder).ok
    bundle_path = result.folder / "packet_bundle.zip"
    data = bytearray(bundle_path.read_bytes())
    data[len(data) // 2] ^= 0xFF
    bundle_path.write_bytes(bytes(data))
    verification = pc.verify_packet_folder(result.folder)
    assert not verification.ok
    assert any("packet_bundle.zip" in problem
               for problem in verification.problems)


def test_receive_ignores_bundle_files(root):
    in_dir = root / "In"
    # A bundle inside a return package dir and a stray bundle next to
    # the packages: neither is audio, neither is a package — both must
    # be ignored, and the real package must still file.
    make_note_package(in_dir, extra={"packet_bundle.zip": b"PK\x03\x04x"})
    (in_dir / "packet_bundle.zip").write_bytes(b"PK\x03\x04 stray")
    report = pr.receive(root)
    assert len(report.filed) == 1
    assert report.incomplete == []
    assert report.audio_rejected == []
