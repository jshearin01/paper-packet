# pc/

The work-PC companion (spec section 9): `packet_build` and
`packet_receive`, plus `WORK-PC-AGENT-PROMPT.md` — the operating prompt
for the coding agent on the work PC, which runs the loop
CONFIRM → CREATE → SEND → SYNC → RECEIVE → READ → ACT.

## Files

| File | What it does |
| --- | --- |
| `packet_common.py` | Shared **stdlib-only** contract code: SHA-256, manifest verification, text-extract parse/build with deterministic block IDs (`p<page>-b<nnn>`), literal trigger-line extraction (spec 7.2), `meta.json` conformance validation, audio detection. |
| `packet_build.py` | CREATE/SEND: renders item PDFs (≥11 pt), extracts text with page + block markers, renders 1920×1200 page images, assembles `packet.pdf` (cover, separators, 5 blank pages), writes `manifest.json` with a SHA-256 for **every** file, enforces the 100-page / 50 MB caps by splitting items across batches, and compiles item 0 (notes from last block, verbatim, anchored notes in document order, plus the labelled "Unconfirmed proposals — not yet confirmed" section). **Refuses to build without explicit scope confirmation.** |
| `packet_receive.py` | RECEIVE/READ/ACT: scans `In\`, **rejects any package containing audio** (logged, left exactly in place, never opened or filed — spec 2.6), skips duplicates, files complete packages byte-identical into `Archive\Filed\`, presents returns **verbatim**, proposes candidate tasks grounded only in literal trigger lines, executes only user-confirmed tasks (file-level via `FileTaskExecutor`; send-type tasks stop at show-exact-content + second yes and are never dispatched by the script), and persists unconfirmed proposals for the next item 0. |
| `config.example.json` | Copy to `config.json`: TabletPacket root, batch caps, batch times. There is intentionally **no transcriber setting** — transcription is tablet-only (spec 10). |
| `tests/test_packet_pc.py` | pytest suite covering the contract: manifest/checksum round-trip, block-ID determinism, item-0 assembly, audio-in-return rejection, trigger extraction (and non-extraction), CONFIRM-gate refusal, caps splitting, duplicate/incomplete handling, ACT ordering + send gating, and a no-speech-recognition-code self-check (AT-16 analogue). |

## Running

```powershell
# Morning / midday / evening batch — scope confirmation is interactive
# unless --yes is passed after the user has confirmed the proposed list.
python packet_build.py --config config.json --spec packet-spec.json

# After the tablet returns land in TabletPacket\In\
python packet_receive.py --root <TabletPacket root>
```

Python is used only where it already exists on the PC through the
user's existing coding-agent tooling (spec 9.1). The core contract code
is stdlib-only; `packet_build`'s PDF work uses the optional PyMuPDF
extra (`pip install pymupdf`) — without it, text sources still build
via a built-in minimal PDF writer, PDF sources are included as-is with
the fidelity gap logged, and page images cannot be rendered (a clear
error, never a silent substitution).

## Hard rules that live here

- The PC **never transcribes** and contains no speech-recognition code
  (a test greps for it). It never receives audio: a return containing
  an audio file is non-conforming, full stop (spec 2.6).
- No packet is built on an assumed scope (`ConfirmationRequired` in
  code, `--yes` on the CLI only after the user's explicit yes) and no
  return-derived task runs without confirmation; outward sends need a
  second yes on the exact final content (spec 9.2/9.3, AT-38/AT-39).
- Compile and format only: no summaries, no re-titling, no dropping
  content. Unconvertible sources are included as-is and logged.
